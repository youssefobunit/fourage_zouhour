import 'dart:convert';

import 'package:flutter/material.dart' hide MaterialType;
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';
import 'package:forage/workspace_assistant_client.dart';

import 'atelier_glass_test.dart' show testLiquidStage;

Stream<List<int>> _events(List<Object> events) => Stream.fromIterable([
  for (final byte in utf8.encode(
    [
      for (final event in events)
        'data: ${event == '[DONE]' ? event : jsonEncode(event)}\r\n\r\n',
    ].join(),
  ))
    [byte],
]);

Map<String, Object?> _chunk(Map<String, Object?> delta, [String? finish]) => {
  'choices': [
    {'delta': delta, 'finish_reason': finish},
  ],
};

void main() {
  test(
    'streams only the reply and reconstructs fragmented tool calls',
    () async {
      final result = await decodeWorkspaceAssistant(
        _events([
          _chunk({
            'content': 'أهلاً',
            'reasoning_content': 'private reasoning',
          }),
          _chunk({
            'tool_calls': [
              {
                'index': 0,
                'function': {
                  'name': 'find_workspace',
                  'arguments': '{"query":"',
                },
              },
            ],
          }),
          _chunk({
            'tool_calls': [
              {
                'index': 0,
                'function': {'arguments': 'BENT-001","open":true}'},
              },
            ],
          }),
          _chunk({}, 'tool_calls'),
          '[DONE]',
        ]),
      ).toList();
      expect(result, hasLength(2));
      expect((result.first as WorkspaceAssistantText).text, 'أهلاً');
      final tool = result.last as WorkspaceAssistantTool;
      expect(tool.name, 'find_workspace');
      expect(tool.arguments, {'query': 'BENT-001', 'open': true});
    },
  );

  test('an interrupted stream cannot deliver a navigation tool', () async {
    await expectLater(
      decodeWorkspaceAssistant(
        _events([
          _chunk({
            'tool_calls': [
              {
                'index': 0,
                'function': {
                  'name': 'find_workspace',
                  'arguments': '{"query":"BENT-001","open":true}',
                },
              },
            ],
          }),
        ]),
      ),
      emitsError(isA<FormatException>()),
    );
  });

  testWidgets(
    'opens a product by reference and reads its depot stock offline',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await _pumpAssistantWorkspace(tester, atelierTheme());

      Future<void> ask(String question) async {
        await tester.enterText(find.byType(TextField).last, question);
        await tester.pump();
        await tester.tap(find.byTooltip('Envoyer'));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('Assistant FORAGE'));
      await tester.pumpAndSettle();
      await ask('Stock de BENT-001 dans Zone 1');
      expect(find.textContaining('Stock disponible : 7 kg'), findsOneWidget);
      await tester.tap(find.byTooltip('Réduire l’assistant'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Assistant FORAGE'), findsNothing);
      expect(find.text('Reprendre le chat'), findsOneWidget);
      await tester.tap(find.text('Reprendre le chat'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Stock disponible : 7 kg'), findsOneWidget);
      await ask('فتح ليا BENT-001');
      expect(find.byType(ProductDetailsPage), findsOneWidget);
      expect(find.byTooltip('Envoyer'), findsOneWidget);

      await tester.tap(find.byTooltip('Réduire l’assistant'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Envoyer'), findsNothing);
      await tester.tap(find.text('Reprendre le chat'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Page ouverte'), findsOneWidget);
      await ask('Ouvre les dépôts');
      await tester.pumpAndSettle();
      expect(find.byType(DepotsPage), findsOneWidget);
      expect(find.byType(ProductDetailsPage), findsNothing);
      expect(find.byTooltip('Envoyer'), findsOneWidget);
      await ask('إفتح صفحة بارامتر');
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('Page ouverte : Paramètres.'), findsOneWidget);
    },
  );

  testWidgets('lists recent catalog products without the model', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final now = DateTime.now();
    await _pumpAssistantWorkspace(
      tester,
      atelierTheme(),
      datedProducts: [
        for (final (name, age) in [
          ('Tube TRS récent', const Duration(days: 2)),
          ('Tôle récente', const Duration(hours: 1)),
          ('Ancienne tôle', const Duration(days: 8)),
        ])
          Product(
            id: now.subtract(age).microsecondsSinceEpoch.toString(),
            name: name,
            width: 0,
            lengthMeters: 0,
            lengthUnit: LengthUnit.meter,
            thickness: 0,
            kind: ProductKind.standard,
            initialStock: 0,
            initialDepotId: 'zone-1',
            material: MaterialType.steel,
          ),
      ],
    );

    await tester.tap(find.byTooltip('Assistant FORAGE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'هل هناك أي منتجات جديدة؟');
    await tester.pump();
    await tester.tap(find.byTooltip('Envoyer'));
    await tester.pumpAndSettle();

    final latest = find.text('Tôle récente');
    final previous = find.text('Tube TRS récent');
    expect(find.textContaining('آخر المنتجات المضافة'), findsOneWidget);
    expect(latest, findsOneWidget);
    expect(previous, findsOneWidget);
    expect(tester.getTopLeft(latest).dy, lessThan(tester.getTopLeft(previous).dy));
    expect(find.text('Ancienne tôle'), findsNothing);
    expect(find.text('BENT-001'), findsNothing);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(find.byType(ProductDetailsPage), findsOneWidget);
  });

  testWidgets('docks the dark desktop panel beside the workspace', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpAssistantWorkspace(tester, atelierDarkTheme());

    await tester.tap(find.byTooltip('Assistant FORAGE'));
    await tester.pumpAndSettle();
    final panel = tester.getRect(
      find.byKey(const ValueKey('workspace-assistant-panel')),
    );
    expect(panel.right, closeTo(1172, 1));
    expect(panel.bottom, closeTo(734, 1));
    expect(panel.width, 430);

    await tester.tap(find.text('Chercher un produit'));
    await tester.pumpAndSettle();
    final composer = tester.widget<TextField>(find.byType(TextField).last);
    expect(composer.controller!.text, 'Cherche ');
    expect(composer.focusNode!.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps the mobile composer above the keyboard', (tester) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await _pumpAssistantWorkspace(tester, atelierTheme());

    await tester.tap(find.byTooltip('Assistant FORAGE'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(MobileGlassNavigation),
        matching: find.text('Produits'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ProductsPage), findsOneWidget);
    expect(find.byTooltip('Envoyer'), findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 315);
    await tester.pumpAndSettle();

    final composer = tester.getRect(find.byType(TextField).last);
    final send = tester.getRect(find.byTooltip('Envoyer'));
    expect(composer.bottom, lessThan(385));
    expect(send.bottom, lessThan(385));
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpAssistantWorkspace(
  WidgetTester tester,
  ThemeData theme, {
  List<Product> datedProducts = const [],
}) async {
  final user = AppUser(
    id: 'stock-user',
    username: 'stock.user',
    fullName: 'Stock User',
    password: '',
    role: UserRole.operator,
    allowedPages: {AppPage.dashboard, AppPage.stock, AppPage.products},
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) =>
          testLiquidStage(context, WorkspaceAssistantHost(child: child!)),
      home: ForageHome(
        user: user,
        users: [user],
        database: _LocalWorkshop(datedProducts),
        onUserAdded: (user) async => user,
        onUserUpdated: (_) async {},
        onLogout: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class _LocalWorkshop extends AppDatabase {
  _LocalWorkshop(this.datedProducts);

  final List<Product> datedProducts;

  @override
  Future<double> meterRate() async => 7;

  @override
  Future<WorkshopData> loadWorkshop() async => WorkshopData(
    products: [
      const Product(
        id: 'bentonite',
        name: 'Bentonite API',
        reference: 'BENT-001',
        width: 0,
        lengthMeters: 0,
        lengthUnit: LengthUnit.meter,
        thickness: 0,
        kind: ProductKind.standard,
        catalogType: CatalogProductType.other,
        stockUnit: InventoryUnit.kilogram,
        initialStock: 7,
        initialDepotId: 'zone-1',
        material: MaterialType.steel,
      ),
      ...datedProducts,
    ],
    depots: const [Depot(id: 'zone-1', name: 'Zone 1')],
    categories: [],
    catalogFamilies: [],
    machines: [],
    operations: [],
    stockAdditions: [],
    suppliers: [],
    clients: [],
    competitors: [],
    transactionPayments: [],
    sales: [],
    stockTransfers: [],
    saleReturns: [],
    payments: [],
    received: {},
  );
}
