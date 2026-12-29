import { readFileSync, readdirSync } from 'node:fs';
import assert from 'node:assert/strict';
import { PGlite } from '../../.security-tools/node_modules/@electric-sql/pglite/dist/index.js';

process.on('uncaughtException', (error) => {
  console.error(error.message, error.code ?? '', error.detail ?? '');
  process.exit(1);
});

const db = new PGlite();
await db.exec(`
  create role anon; create role authenticated; create role service_role bypassrls;
  create schema auth;
  create table auth.users(id uuid primary key,email text,raw_user_meta_data jsonb default '{}',raw_app_meta_data jsonb default '{}');
  create function auth.uid() returns uuid language sql stable as
    $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
  create function auth.jwt() returns jsonb language sql stable as
    $$ select coalesce(nullif(current_setting('request.jwt.claims', true),'')::jsonb, '{}'::jsonb) $$;
  grant usage on schema public,auth to anon,authenticated,service_role;
  grant execute on function auth.uid() to public;
  alter default privileges in schema public grant all on tables to anon,authenticated,service_role;
  alter default privileges in schema public grant execute on functions to anon,authenticated,service_role;
`);
const accountingMigration = '202612120007_accounting_payments.sql';
// Run pre-accounting fixtures while operators still exist, then apply the
// account conversion and the later migrations in deployment order.
const files = readdirSync('supabase/migrations').filter(f=>f.endsWith('.sql')).sort();
const migrations = files.filter(f=>f < accountingMigration);
for (const file of migrations) {
  if (file === '202612010001_developer_access.sql') {
    await db.exec(`
      insert into auth.users(id,email,raw_app_meta_data)
      values('10000000-0000-0000-0000-000000000099','soussurbainef@gmail.com','{"forage_managed":true}');
      update profiles set role='admin' where email='soussurbainef@gmail.com';
    `);
  }
  await db.exec(readFileSync(`supabase/migrations/${file}`,'utf8'));
}
// Re-running the security migrations must not duplicate policies or lose data.
for (const file of migrations.filter(f=>f >= '202611170001')) await db.exec(readFileSync(`supabase/migrations/${file}`,'utf8'));
await db.exec("delete from auth.users where id='10000000-0000-0000-0000-000000000099'");
const admin='10000000-0000-0000-0000-000000000001';
const worker='10000000-0000-0000-0000-000000000002';
const visitor='10000000-0000-0000-0000-000000000003';
const outsider='10000000-0000-0000-0000-000000000004';
const owner='10000000-0000-0000-0000-000000000005';
const device='device-secret-012345678901234567890';
const nonce='login-nonce-0123456789';
for (const [id,role] of [[admin,'admin'],[worker,'operator'],[visitor,'visitor']]) {
  await db.query(`insert into auth.users(id,email,raw_app_meta_data) values($1,$2,'{"forage_managed":true}')`,[id,`${role}@example.com`]);
  await db.query(`update public.profiles set role=$2,allowed_pages=case when $2='operator' then array['machines'] else '{}' end,writable_pages=case when $2='operator' then array['machines'] else '{}' end where id=$1`,[id,role]);
}
await db.query(`insert into auth.users(id,email,raw_user_meta_data) values($1,'outside@example.com','{"role":"admin","forage_managed":true}')`,[outsider]);
assert.equal((await db.query('select status from profiles where id=$1',[outsider])).rows[0].status,'dismissed');
let checks=1;
async function asUser(user,sql,params=[],role='authenticated') {
  await db.exec('begin');
  try {
    await db.query(`select set_config('request.jwt.claim.sub',$1,true),set_config('request.headers',$2,true)`,
      [user,JSON.stringify({'x-forage-device-id':device,'x-forage-login-nonce':nonce})]);
    await db.exec(`set local role ${role}`);
    const result=await db.query(sql,params);
    await db.exec('commit'); return result;
  } catch(error) { await db.exec('rollback'); throw error; }
}
async function denied(label,fn) {
  await assert.rejects(fn, undefined, label); checks++; console.log(`PASS ${label}`);
}
await denied('anonymous RPC',()=>asUser('',`select public.record_forage_device_login('Phone',$1)`,[nonce],'anon'));
await denied('device self-approval via login history',()=>asUser(worker,`select public.record_forage_device_login('Phone',$1)`,[nonce]));
assert.equal((await db.query('select count(*)::int n from trusted_devices where user_id=$1',[worker])).rows[0].n,0);
await denied('direct device insert',()=>asUser(worker,`insert into trusted_devices(user_id,device_id) values($1,$2)`,[worker,device]));
const request=(await asUser(worker,`select request_device_access($1,'Phone',$2) result`,[device,nonce])).rows[0].result;
assert.equal(request.status,'pending'); checks++;
await denied('worker approves own device',()=>asUser(worker,`select decide_device_access_request($1,true,false)`,[request.request_id]));
await asUser(admin,`select decide_device_access_request($1,true,false)`,[request.request_id]);
await asUser(worker,`select record_forage_device_login('Phone',$1)`,[nonce]);
await asUser(worker,`select record_forage_device_login('Phone',$1)`,[nonce]);
assert.equal((await db.query('select count(*)::int n from forage_device_sessions where user_id=$1',[worker])).rows[0].n,1); checks++;
const tables=['products','categories','machines','operations','stock_additions','suppliers','clients','sales','competitors','transaction_payments','stock_transfers','sale_returns','operator_payments','depots'];
const snapshot=Object.fromEntries(tables.map(t=>[t,[]]));
snapshot.machines=[{id:'machine-1',name:'Machine',operator_ids:JSON.stringify([worker]),copies:1,type:'standard',inputs:'["p-1"]',output:'p-2',units:'[]',temporary:0}];
snapshot.operator_payments=[{id:'pay-1',operator_id:worker,amount:100,paid_at:1700000000000}];
await asUser(admin,`insert into workshop_snapshots(id,snapshot) values('main',$1)`,[JSON.stringify(snapshot)]); checks++;
assert.equal((await asUser(outsider,'select * from workshop_snapshots')).rows.length,0); checks++;
await denied('unapproved workshop RPC',()=>asUser(outsider,'select get_forage_workshop()'));
assert.equal((await asUser(worker,'select * from workshop_snapshots')).rows.length,0); checks++;
assert.deepEqual((await asUser(worker,'select get_forage_workshop() data')).rows[0].data.operator_payments,[]); checks++;
async function changeWorkshop(user, modify) {
  const data=(await asUser(user,'select get_forage_workshop() data')).rows[0].data;
  modify(data);
  return asUser(user,'select save_forage_workshop($1)',[JSON.stringify(data)]);
}
// RLS UPDATE hides forbidden rows rather than necessarily raising an error.
assert.equal((await asUser(worker,"update profiles set role='admin' where id=$1 returning id",[worker])).rows.length,0); checks++;
await denied('last admin demotion',()=>asUser(admin,"update profiles set role='visitor' where id=$1",[admin]));
await denied('malformed snapshot',()=>asUser(admin,"update workshop_snapshots set snapshot='[]'"));
await denied('unknown table / credential upload',()=>asUser(admin,"update workshop_snapshots set snapshot=snapshot || '{\"users\":[]}'"));
await denied('operator machine reassignment',()=>changeWorkshop(worker,s=>s.machines[0].operator_ids='[]'));
const operation={id:'op-1',machine_id:'machine-1',operator_id:worker,product_id:'p-1',pieces:3,started_at:1700000000000,completion_draft:0,validated_at:null,finished_at:null,
source_depot_id:'general-depot',machine_unit_number:1,needs_review:0,scrap_pieces:0,external_production:0,remainder_pieces:0};
await changeWorkshop(worker,s=>s.operations=[operation]); checks++;
await denied('operator self-validation',()=>changeWorkshop(worker,s=>s.operations[0].validated_at=1700000000001));
await denied('negative quantity',()=>changeWorkshop(worker,s=>s.operations[0].pieces=-1));
await denied('missing required fields',()=>changeWorkshop(admin,s=>delete s.operations[0].product_id));
await denied('null required fields',()=>changeWorkshop(admin,s=>s.operations[0].product_id=null));
await denied('unbalanced production',()=>changeWorkshop(worker,s=>Object.assign(s.operations[0],{finished_at:1700000000001,completion_draft:1,output_pieces:4})));
await denied('private data injection',()=>changeWorkshop(worker,s=>s.operator_payments=snapshot.operator_payments));
assert.equal((await asUser(admin,'select get_forage_workshop() data')).rows[0].data.operator_payments[0].amount,100); checks++;
await changeWorkshop(worker,s=>Object.assign(s.operations[0],{finished_at:1700000000001,completion_draft:1,output_pieces:3})); checks++;
await denied('invalid stored control character',()=>asUser(admin,"update workshop_snapshots set snapshot=jsonb_set(snapshot,'{machines,0,name}',to_jsonb('Atelier' || chr(1)))"));
await denied('security log deletion',()=>asUser(admin,'delete from forage_security_events'));
await denied('rate limiter is server only',()=>asUser(worker,'select consume_forage_admin_request($1)',[worker]));
for(let i=0;i<10;i++) assert.equal((await asUser('', 'select consume_forage_admin_request($1) ok',[admin],'service_role')).rows[0].ok,true);
assert.equal((await asUser('', 'select consume_forage_admin_request($1) ok',[admin],'service_role')).rows[0].ok,false); checks++;
await asUser(admin,"select set_forage_device_status(id,'blocked') from trusted_devices where user_id=$1",[worker]);
await denied('blocked device cannot record login',()=>asUser(worker,`select record_forage_device_login('Phone',$1)`,[nonce]));
assert.equal((await asUser(worker,'select * from workshop_snapshots')).rows.length,0); checks++;
await db.query(`insert into auth.users(id,email,raw_app_meta_data) values($1,'owner@younes.com','{"forage_managed":true}')`,[owner]);
await db.query(`update public.profiles set role='admin',allowed_pages=array['dashboard','products','stock','machines','team','validation','analytics'],writable_pages=array['dashboard','products','stock','machines','team','validation','analytics'] where id=$1`,[owner]);
assert.equal((await asUser(owner,'select is_forage_owner() owner')).rows[0].owner,true); checks++;
await denied('non-owner admin permanent deletion',()=>changeWorkshop(admin,s=>s.machines=[]));
await changeWorkshop(owner,s=>s.machines=[]); checks++;
const product = {
  id:'catalog-item',name:'Pièce',reference:'CAT-1',width:0,length_meters:0,
  length_unit:'meter',thickness:0,manufactured:1,kind:'manufactured',
  diameter_is_external:1,diameter_calculated_from_dimensions:0,hose_unit:'piece',
  initial_stock:0,initial_depot_id:'general-depot',material_type:'steel'
};
const family = {id:'family-1',name:'Forets',product_ids:[product.id]};
await changeWorkshop(owner,s=>{
  s.products=[product];
  s.categories=[{
    id:'category-1',name:'Forage',product_ids:JSON.stringify([product.id]),
    families:JSON.stringify([family])
  }];
});
const readCategory = async () =>
  (await asUser(owner,'select get_forage_workshop(true) data')).rows[0].data.categories[0];
assert.deepEqual(JSON.parse((await readCategory()).families),[family]); checks++;
await changeWorkshop(owner,s=>{
  assert.equal(s.categories[0].families,undefined);
  // Old app versions can drop manufactured IDs from the flat category list.
  s.categories[0].product_ids='[]';
});
assert.deepEqual(JSON.parse((await readCategory()).product_ids),[product.id]); checks++;
assert.deepEqual(JSON.parse((await readCategory()).families),[family]); checks++;
await denied('unapproved family catalog read',()=>asUser(outsider,'select get_forage_workshop(true)'));
await denied('family product outside its category',()=>changeWorkshop(owner,s=>{
  s.categories[0].families=JSON.stringify([{...family,product_ids:['different-item']}]);
}));
await denied('product assigned to two families in one category',()=>changeWorkshop(owner,s=>{
  s.categories[0].families=JSON.stringify([family,{...family,id:'family-2',name:'Autres'}]);
}));
await denied('stored family markup',()=>changeWorkshop(owner,s=>{
  s.categories[0].families=JSON.stringify([{...family,name:'<script>'}]);
}));
const catalogFamily={id:'root-family',name:'Équipement de forage',category_ids:'["category-1"]'};
await changeWorkshop(owner,s=>s.catalog_families=[catalogFamily]);
const readCatalog = async () =>
  (await asUser(owner,'select get_forage_workshop(true,true) data')).rows[0].data;
assert.deepEqual((await readCatalog()).catalog_families,[catalogFamily]); checks++;
await changeWorkshop(owner,s=>{
  assert.equal(s.catalog_families,undefined);
  s.categories[0].name='Forage et accessoires';
});
assert.deepEqual((await readCatalog()).catalog_families,[catalogFamily]); checks++;
await denied('unknown category in a catalog family',()=>changeWorkshop(owner,s=>{
  s.catalog_families=[{...catalogFamily,category_ids:'["not-a-category"]'}];
}));
await denied('one category assigned to two catalog families',()=>changeWorkshop(owner,s=>{
  s.catalog_families=[catalogFamily,{...catalogFamily,id:'another',name:'Autres'}];
}));
const readSync = async (user, revision = null) =>
  (await asUser(user, 'select read_forage_sync($1,$2) data', [user,revision])).rows[0].data;
await denied('sync requires an approved device',()=>readSync(outsider));
await denied('sync rejects a mismatched account',()=>asUser(admin,
  'select read_forage_sync($1,null)', [owner]));
const beforeSync = await readSync(admin);
assert.ok(beforeSync.revision);
assert.deepEqual(await readSync(admin, beforeSync.revision), {
  revision: beforeSync.revision, unchanged: true,
}); checks++;
beforeSync.snapshot.categories[0].name = 'Catalogue synchronisé';
const afterSync = (await asUser(admin, 'select write_forage_sync($1,$2,$3) data',
  [admin,beforeSync.revision,JSON.stringify(beforeSync.snapshot)])).rows[0].data;
assert.notEqual(afterSync.revision, beforeSync.revision);
assert.equal(afterSync.snapshot.categories[0].name, 'Catalogue synchronisé'); checks++;
beforeSync.snapshot.categories[0].name = 'Écriture obsolète';
const staleWrite = await asUser(admin, 'select write_forage_sync($1,$2,$3) data',
  [admin,beforeSync.revision,JSON.stringify(beforeSync.snapshot)]);
assert.equal(staleWrite.rows[0].data,null);
assert.equal((await readSync(admin)).snapshot.categories[0].name,'Catalogue synchronisé'); checks++;
const protectedWrite = structuredClone(afterSync.snapshot);
protectedWrite.products = [];
await denied('sync keeps server-side owner permissions',()=>asUser(admin,
  'select write_forage_sync($1,$2,$3)',
  [admin,afterSync.revision,JSON.stringify(protectedWrite)]));
const accounting = readFileSync(`supabase/migrations/${accountingMigration}`, 'utf8');
await db.exec(accounting);
await db.exec(accounting);
assert.equal((await db.query('select role from profiles where id=$1', [worker])).rows[0].role, 'accountant');
await asUser(admin, "select set_forage_device_status(id,'active') from trusted_devices where user_id=$1", [worker]);
await asUser(worker, "select record_forage_device_login('Phone',$1)", [nonce]);
await denied('accountant cannot read workshop data', () => readSync(worker));
assert.ok((await asUser(worker, 'select get_forage_accounting_payments(false,0) data')).rows[0].data.operations);
checks += 2;
const paymentStatusMigration = '202612250002_operation_payment_statuses.sql';
for (const file of files.filter(f=>f > accountingMigration && f < paymentStatusMigration)) {
  await db.exec(readFileSync(`supabase/migrations/${file}`,'utf8'));
}

// Both additions must also be safe to reapply after the original migrations.
for (const file of ['202612220001_direct_tube_production.sql','202612220002_accounting_payment_status.sql']) {
  await db.exec(readFileSync(`supabase/migrations/${file}`,'utf8'));
}
for (const file of files.filter(f=>f >= paymentStatusMigration)) {
  await db.exec(readFileSync(`supabase/migrations/${file}`,'utf8'));
}

// Link a sheet to a tube once and record a finished batch without a pending order.
const manager = visitor;
await db.query("update profiles set role='machineManager', allowed_pages='{machines}', writable_pages='{machines}' where id=$1", [manager]);
for (const id of [admin, manager, owner]) {
  await db.query("insert into trusted_devices(user_id,device_id,access_status) values($1,$2,'active') on conflict do nothing", [id,device]);
}
const sheet = {...product,id:'sheet',reference:'S1',name:'Tôle',kind:'standard',catalog_type:'sheet',manufactured:0,initial_stock:12,width:1.5};
const tube = {...product,id:'tube',reference:'T1',name:'Tube',catalog_type:'trsTube'};
const montage = {...tube,id:'tube-montage-3000',reference:'T3',parent_product_id:'tube',width:3};
const tube2 = {...tube,id:'tube-2',reference:'T2'};
const montage2 = {...montage,id:'tube-2-montage-3000',parent_product_id:tube2.id};
const purchase = {id:42,product_id:'sheet',depot_id:'general-depot',pieces:1,quantity:1,unit:'piece',
  receipt_number:'B42',created_at:1700000000000,images:'[]',transport_charge:'none',draft:1};
const sale = {...purchase,id:'sale',client_id:'client'};
delete sale.receipt_number;
const data = (await db.query("select snapshot from workshop_snapshots where id='main'")).rows[0].snapshot;
data.products.push(sheet,tube,montage,tube2,montage2);
data.categories.push({id:'sheets',name:'Tôles',product_ids:'["sheet"]'}, {id:'tubes',name:'Tubes',product_ids:'["tube","tube-2"]'});
data.depots.push({id:'general-depot',name:'Stock',depot_type:'stock'},{id:'workshop',name:'Atelier',depot_type:'production'},
  {id:'waste',name:'Déchets',depot_type:'stock'});
data.stock_additions.push(purchase);
data.sales.push(sale);
await asUser(owner, "update workshop_snapshots set snapshot=$1 where id='main'", [JSON.stringify(data)]);
const managerCatalog = (await asUser(manager,
  'select read_forage_sync($1,null,true,true,true,true) data',[manager])).rows[0].data.snapshot;
assert.equal(managerCatalog.products.find(p=>p.id===montage.id).parent_product_id,tube.id);
assert.equal(managerCatalog.depots.find(d=>d.id==='workshop').depot_type,'production');
checks += 2;
const team = 'a'.repeat(32), machine = 'b'.repeat(32), batch = 'c'.repeat(32);
await asUser(admin, "select save_forage_production_team($1,'Équipe',7)",[team]);
await asUser(admin, "select save_forage_order_machine($1,'Rouleuse','roulage','workshop',null,$2,'AAAA',null)",[machine,team]);
await asUser(admin, "select save_forage_production_categories('roulage','{sheets}','{tubes}')");
const configure = (uid, counts) => asUser(uid,
  "select save_forage_tube_link('roulage','tube','sheet','general-depot',$1)",[JSON.stringify(counts)]);
await assert.rejects(configure(manager,{[montage.id]:2}),{code:'42501'});
await assert.rejects(configure(admin,{[montage.id]:0}),{code:'22023'});
await assert.rejects(configure(admin,{[sheet.id]:1}),{code:'22023'});
const linkRoulage = (uid, tubes, expected={}) => asUser(uid,
  'select save_forage_roulage_tube_links($1,$2,$3,$4)',
  [sheet.id,'general-depot',JSON.stringify(tubes),JSON.stringify(expected)]);
const setWasteDepot = (uid, id) => asUser(uid, 'select save_forage_roulage_waste_depot($1)', [id]);
await assert.rejects(linkRoulage(manager,{[tube.id]:{[montage.id]:2}}), {code:'42501'});
await linkRoulage(admin,{[tube.id]:{[montage.id]:2},[tube2.id]:{[montage2.id]:3}});
await assert.rejects(linkRoulage(admin,{}), /Tube link changed/);
await assert.rejects(setWasteDepot(manager,'waste'), {code:'42501'});
await assert.rejects(setWasteDepot(admin,'general-depot'), /Invalid Roulage waste depot/);
checks += 3;
const production = async () => (await asUser(manager,
  'select read_forage_production($1,null) data', [manager])).rows[0].data;
const revision = (await production()).tube_links[0].revision;
assert.equal((await production()).tube_links.length,2);
const record = (id, tubes, scrap, link=revision) => asUser(manager,
  'select record_forage_tube_production($1,$2,$3,$4,$5,$6)',[id,machine,link,montage.id,tubes,scrap]);
await assert.rejects(record(batch,0,1),{code:'22023'});
await assert.rejects(record(batch,1,-1),{code:'22023'});
await assert.rejects(record(batch,4,1),/Roulage waste depot required/);
await setWasteDepot(admin,'waste');
assert.equal((await production()).roulage_waste_depot_id,'waste');
await record(batch,4,1);
await record(batch,4,1);
await assert.rejects(record(batch,4,2),{code:'23505'});
checks += 3;
const finished = await production();
assert.deepEqual(finished.movements.map(m=>[m.product_id,m.depot_id,m.pieces]).sort(),
  [['scrap-sheet','waste',1],['sheet','general-depot',-9],['tube-montage-3000','workshop',4]]);
const wasteStock = (await db.query(`select pieces from public.workshop_snapshots w
  cross join lateral public.forage_snapshot_stock(w.snapshot) stock
  where w.id='main' and stock.product_id='scrap-sheet' and stock.depot_id='waste'`)).rows[0];
assert.equal(Number(wasteStock.pieces),1);
const wasteSnapshot = (await db.query("select snapshot from workshop_snapshots where id='main'")).rows[0].snapshot;
assert.equal(wasteSnapshot.products.find(p=>p.id==='scrap-sheet').production_input,0);
const wasteSale = {
  ...sale, id:'waste-sale', product_id:'scrap-sheet', depot_id:'waste', draft:0,
};
await asUser(owner, 'select save_forage_workshop($1)', [
  JSON.stringify({...wasteSnapshot, sales:[...wasteSnapshot.sales,wasteSale]}),
]);
const remainingWaste = (await db.query(`select pieces from public.workshop_snapshots w
  cross join lateral public.forage_snapshot_stock(w.snapshot) stock
  where w.id='main' and stock.product_id='scrap-sheet' and stock.depot_id='waste'`)).rows[0];
assert.equal(Number(remainingWaste.pieces),0);
assert.equal(finished.orders.length,1);
assert.equal(finished.orders[0].state,'completed');
assert.equal(finished.orders[0].scrap_quantity,1);
assert.equal(finished.orders[0].produced_meters,12);
const payroll = (await asUser(worker,'select read_forage_team_payroll() data')).rows[0].data;
assert.equal(payroll.orders[0].produced_meters,12);
checks += 6;
await assert.rejects(record('d'.repeat(32),2,0), {code:'23514'});
await configure(admin,{[montage.id]:1});
await assert.rejects(record('d'.repeat(32),1,0), /Tube link changed/);
await record('d'.repeat(32),3,0,(await production()).tube_links[0].revision);
assert.equal((await production()).orders.length,2);
await asUser(admin, "select save_forage_tube_link('roulage','tube',null,null,'{}')");
await asUser(admin, "select save_forage_tube_link('roulage','tube-2',null,null,'{}')");
assert.deepEqual((await production()).tube_links,[]);
checks += 14;

// Historical records inform the status, while only a boolean is editable.
const status = async paid => (await asUser(worker,
  "select get_forage_accounting_payments($1,0) data",[paid])).rows[0].data.operations;
const saveStatus = (user,kind,id,paid) => asUser(user,
  "select save_forage_accounting_payment_status($1,$2,1700000000000,$3)",[kind,id,paid]);
const legacyAllocation = [{source:'forageZouhour',mode:'Espèces',amount:10}];
await db.query(`insert into public.forage_accounting_payments
  (kind,operation_id,operation_created_at,allocations,paid_at)
  values ('sale','sale',1700000000000,$1,now()),
    ('purchase','42',1700000000000,'[]',null)`, [JSON.stringify(legacyAllocation)]);
assert.equal((await status(true)).find(r=>r.id==='sale').paid, true);
assert.equal((await status(false)).find(r=>r.id==='42').confirmed_unpaid,true);
await assert.rejects(saveStatus(manager,'sale','sale',false),{code:'42501'});
await assert.rejects(saveStatus(worker,'sale','missing',false),{code:'P0002'});
await assert.rejects(asUser(worker,
  'select save_forage_accounting_payment($1,$2,1700000000000,$3)',
  ['sale','sale',JSON.stringify(legacyAllocation)]), {code:'42501'});
for (const [kind,id] of [['purchase','42'], ['sale','sale']]) {
  await saveStatus(worker,kind,id,false);
  const unpaid = (await status(false)).find(r=>r.id===id);
  assert.equal(unpaid.confirmed_unpaid,true);
  assert.equal(unpaid.paid,false);
  assert.equal('allocations' in unpaid,false);
  await saveStatus(worker,kind,id,true);
  await saveStatus(worker,kind,id,true);
  assert.equal((await status(false)).some(r=>r.id===id),false);
  assert.equal((await status(true)).find(r=>r.id===id).paid,true);
  assert.equal('allocations' in (await status(true)).find(r=>r.id===id),false);
  await saveStatus(worker,kind,id,false);
  assert.equal((await status(false)).find(r=>r.id===id).confirmed_unpaid,true);
  checks += 7;
}
assert.deepEqual((await db.query("select allocations from public.forage_accounting_payments where operation_id='sale'")).rows[0].allocations, legacyAllocation);
checks += 6;

// A capture is a handoff, and its original photos survive completion.
const captures = {sale:'1'.repeat(32), purchase:'2'.repeat(32), consumption:'3'.repeat(32)};
const capturedPhotos = Array(10).fill('/9j/2Q==');
const submitCapture = (user, kind, photos, title = null) => asUser(user,
  'select submit_forage_operation_capture($1,$2,$3,$4)',
  [captures[kind], kind, title, JSON.stringify(photos)]);
const readCaptures = async user => (await asUser(user,
  'select list_forage_operation_captures() data')).rows[0].data;
const completeCapture = (user, kind, lines, attempt = '4'.repeat(32)) => asUser(user,
  'select complete_forage_operation_capture($1,$2,$3)',
  [captures[kind], attempt, JSON.stringify(lines)]);
const captureStock = {
  product_id:sheet.id, depot_id:'general-depot', pieces:1, quantity:1,
  unit:'piece', operation_date:'2026-12-25', images:'[]', transport_charge:'none'
};
const captureSale = {...captureStock, client_id:'client'};
const capturePurchase = {...captureStock, supplier_id:'supplier', receipt_number:'B-CAP'};
const captureConsumption = {
  product_id:sheet.id, depot_id:'general-depot', pieces:1,
  operation_date:'2026-12-25', beneficiary:'Atelier'
};

await assert.rejects(submitCapture(admin, 'sale', capturedPhotos), {code:'42501'});
await assert.rejects(submitCapture(manager, 'sale', []), {code:'22023'});
await assert.rejects(submitCapture(manager, 'sale', [...capturedPhotos,'/9j/2Q==']), {code:'22023'});
await submitCapture(manager, 'sale', capturedPhotos, '  Pièce à vendre  ');
await submitCapture(manager, 'sale', capturedPhotos, 'Pièce à vendre');
await submitCapture(manager, 'purchase', capturedPhotos);
await submitCapture(manager, 'consumption', capturedPhotos);
await assert.rejects(readCaptures(manager), {code:'42501'});
await assert.rejects(readCaptures(worker), {code:'42501'});
await assert.rejects(completeCapture(manager, 'sale', [captureSale]), {code:'42501'});
const qr = await asUser(manager, `
  with session as materialized (
    select set_config('request.jwt.claims','{"session_id":"70000000-0000-0000-0000-000000000001"}',true)
  ) select start_forage_phone_photo_batch('operationCapture',10) id from session
`);
assert.deepEqual((await db.query(
  'select purpose, photo_limit from forage_phone_photo_requests where id=$1',
  [qr.rows[0].id]
)).rows[0], {purpose:'operationCapture', photo_limit:10});
const pending = await readCaptures(admin);
assert.equal(pending.length, 3);
assert.equal(pending.find(row=>row.kind==='sale').title, 'Pièce à vendre');
assert.equal(pending.find(row=>row.kind==='purchase').title, null);
assert.equal(pending[0].photo_count, 10);
assert.deepEqual((await asUser(admin, 'select read_forage_operation_capture_photos($1) data',
  [captures.sale])).rows[0].data, capturedPhotos);

await changeWorkshop(owner, workshop => {
  workshop.products.find(row=>row.id===sheet.id).initial_stock = 20;
  workshop.clients.push({id:'client', name:'Client', company:'', phone:'', ice:'', images:'[]'});
  workshop.suppliers.push({id:'supplier', name:'Fournisseur', company:'', contact:'', images:'[]'});
});
await assert.rejects(completeCapture(admin, 'sale', [{...captureSale, pieces:1000}]), {code:'23514'});
await assert.rejects(completeCapture(admin, 'purchase', [capturePurchase,
  {...capturePurchase, product_id:'missing'}]), {code:'22023'});
assert.equal((await readCaptures(admin)).length, 3);

await completeCapture(admin, 'sale', [captureSale]);
await completeCapture(admin, 'sale', [captureSale]);
await assert.rejects(completeCapture(admin, 'sale', [captureSale], '5'.repeat(32)), {code:'P0002'});
await db.query("update profiles set role='validation', allowed_pages='{stock}', writable_pages='{stock}' where id=$1", [worker]);
await completeCapture(worker, 'purchase', [capturePurchase, {...capturePurchase, pieces:2, quantity:2}]);
await completeCapture(admin, 'consumption', [captureConsumption]);
assert.deepEqual(await readCaptures(admin), []);
const capturedWorkshop = (await db.query("select snapshot from workshop_snapshots where id='main'")).rows[0].snapshot;
const capturedSale = capturedWorkshop.sales.filter(row=>row.id===captures.sale);
assert.equal(capturedSale.length, 1);
assert.equal(capturedSale[0].draft, 1);
assert.deepEqual(JSON.parse(capturedSale[0].images), capturedPhotos);
const capturedPurchases = capturedWorkshop.stock_additions.filter(row=>row.receipt_number==='B-CAP');
assert.deepEqual(capturedPurchases.map(row=>row.draft), [1, 1]);
assert.deepEqual(JSON.parse(capturedPurchases[0].images), capturedPhotos);
const capturedConsumption = (await db.query('select photo_count, images from forage_stock_consumptions where id=$1',
  [captures.consumption])).rows[0];
assert.equal(capturedConsumption.photo_count, 10);
assert.deepEqual(JSON.parse(capturedConsumption.images), capturedPhotos);
for (const [signature, count] of [
  ['($1,null)', 4],
  ['($1,null,true,true,true,true)', 4],
  ['($1,null,true,true,true,true,true)', 10],
]) {
  const synced = (await asUser(admin, `select read_forage_sync${signature} data`, [admin])).rows[0].data;
  assert.equal(synced.snapshot.stock_consumptions.find(row=>row.id===captures.consumption).photo_count, count);
}
checks += 28;

console.log(`Passed ${checks} database security checks and migration replay.`);
await db.close();
