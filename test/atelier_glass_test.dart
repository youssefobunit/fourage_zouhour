import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forage/main.dart';

const previewDirectory = String.fromEnvironment('ATELIER_PREVIEW_DIRECTORY');
const previewFont = String.fromEnvironment('ATELIER_PREVIEW_FONT');

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final dark in [false, true]) {
      testWidgets(
        'wallpaper stays in place on ${platform.name} (dark: $dark)',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final frameKey = GlobalKey();
          final navigator = GlobalKey<NavigatorState>();
          final theme = dark ? atelierDarkTheme() : atelierTheme();
          await tester.pumpWidget(
            RepaintBoundary(
              key: frameKey,
              child: MaterialApp(
                navigatorKey: navigator,
                theme: theme.copyWith(
                  platform: platform,
                  scaffoldBackgroundColor: Colors.transparent,
                ),
                builder: (_, child) => AtelierLiquidStage(
                  dark: dark,
                  fixedWallpaper: true,
                  child: child!,
                ),
                home: const Scaffold(body: Aura(child: SizedBox.expand())),
              ),
            ),
          );
          final stage = tester.element(find.byType(AtelierLiquidStage));
          await tester.runAsync(() async {
            await precacheImage(
              AssetImage(
                'assets/atelier-wallpaper-${dark ? 'dark' : 'light'}.png',
              ),
              stage,
            );
          });
          await tester.pumpAndSettle();

          Future<List<int>> sampleEdges() async {
            final frame =
                frameKey.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary;
            return (await tester.runAsync(() async {
              final image = await frame.toImage();
              try {
                final pixels = (await image.toByteData())!;
                return [
                  for (final y in [180, image.height - 9])
                    for (final x in [8, image.width - 9])
                      pixels.getUint32((y * image.width + x) * 4),
                ];
              } finally {
                image.dispose();
              }
            }))!;
          }

          final wallpaper = await sampleEdges();
          expect(wallpaper.toSet().length, greaterThan(1));
          for (final page in [
            const FormShell(
              title: 'Ajouter un produit',
              child: SizedBox(height: 72),
            ),
            const ManagementScreen(
              title: 'Registres',
              child: SizedBox.expand(),
            ),
          ]) {
            navigator.currentState!.push<void>(
              MaterialPageRoute(builder: (_) => page),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
            expect(
              await sampleEdges(),
              everyElement(predicate<int>((pixel) => (pixel & 0xff) == 0xff)),
            );
            await tester.pumpAndSettle();
            expect(await sampleEdges(), wallpaper);
            navigator.currentState!.pop();
            await tester.pumpAndSettle();
            expect(await sampleEdges(), wallpaper);
          }
        },
      );
    }
  }

  testWidgets('glass dashboard and mobile navigation work on a compact phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 670));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var openedCategories = false;
    var page = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: testLiquidStage(context, child),
        ),
        home: dashboard(
          onCategories: () => openedCategories = true,
          onNavigate: (value) => page = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Évolution du stock'), findsOneWidget);
    final categories = find.text('Catégories');
    await tester.ensureVisible(categories);
    await tester.pumpAndSettle();
    final press = await tester.startGesture(tester.getCenter(categories));
    await tester.pump(const Duration(milliseconds: 100));
    expect(openedCategories, isFalse);
    await press.up();
    await tester.pumpAndSettle();
    expect(openedCategories, isTrue);
    await tester.tap(
      find.descendant(
        of: find.byType(MobileGlassNavigation),
        matching: find.text('Stock'),
      ),
    );
    expect(page, 2);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'one mobile glass indicator follows rapid taps on ${platform.name}',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 610));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var selected = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: atelierTheme().copyWith(platform: platform),
            builder: testLiquidStage,
            home: StatefulBuilder(
              builder: (_, setState) => Scaffold(
                bottomNavigationBar: MobileGlassNavigation(
                  index: selected,
                  showTeam: true,
                  onTap: (index) => setState(() => selected = index),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final indicator = find.byKey(const ValueKey('mobile-tab-indicator'));
        final first = tester.getCenter(indicator);
        await tester.tap(find.text('Produits'));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.tap(find.text('Équipe'));
        await tester.pumpAndSettle();
        expect(selected, 4);
        expect(indicator, findsOneWidget);
        expect(tester.getCenter(indicator).dx, greaterThan(first.dx));
        expect(
          tester.getCenter(indicator).dx,
          closeTo(tester.getCenter(find.text('Équipe')).dx, 1),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('home header opens analytics, activity and profile actions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 570));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var openedAnalytics = false;
    var openedActivity = false;
    var openedExport = false;
    String? savedName;
    final appearance = ValueNotifier(ForageAppearance.light);
    addTearDown(appearance.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme().copyWith(platform: TargetPlatform.iOS),
        builder: (context, child) => ValueListenableBuilder(
          valueListenable: appearance,
          builder: (_, value, _) => ForageAppearanceScope(
            appearance: value,
            onChanged: (mode) => appearance.value = mode,
            child: child!,
          ),
        ),
        home: dashboard(
          onAnalytics: () => openedAnalytics = true,
          onActivity: () => openedActivity = true,
          onExport: () => openedExport = true,
          onRenameProfile: (name) async => savedName = name,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Analyses'));
    await tester.tap(find.byTooltip('Notifications et contrôles'));
    expect(openedAnalytics && openedActivity, isTrue);
    await tester.tap(find.byTooltip('Profil'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('Connexion biométrique'), findsOneWidget);
    final mode = find.descendant(
      of: find.widgetWithText(ListTile, 'Mode d’affichage'),
      matching: find.byType(Switch),
    );
    expect(mode, findsOneWidget);
    await tester.tap(mode);
    await tester.pumpAndSettle();
    expect(appearance.value, ForageAppearance.dark);
    expect(find.text('Mode sombre violet'), findsOneWidget);
    await tester.tap(find.text('Modifier le profil'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Nouveau nom');
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(savedName, 'Nouveau nom');
    expect(find.text('Nouveau nom'), findsOneWidget);
    final export = find.text('Exporter vers Excel');
    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(openedExport, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'glass login submits the existing credentials on a narrow phone',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 590));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      (String, String)? submitted;
      await tester.pumpWidget(
        MaterialApp(
          theme: atelierTheme().copyWith(platform: TargetPlatform.android),
          builder: testLiquidStage,
          home: LoginPage(
            onLogin: (email, secret) async {
              submitted = (email, secret);
              return const LoginResult.failure(LoginFailure.invalidCredentials);
            },
            onApprovedDeviceLogin: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'test@example.com');
      await tester.enterText(find.byType(TextField).last, 'mock-password');
      final reveal = find.byTooltip('Afficher le mot de passe');
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isTrue,
      );
      await tester.ensureVisible(reveal);
      await tester.tap(reveal);
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isFalse,
      );
      await tester.tap(find.byTooltip('Masquer le mot de passe'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).last).obscureText,
        isTrue,
      );
      final submit = find.widgetWithText(FilledButton, 'Connexion');
      await tester.ensureVisible(submit);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(submitted, ('test@example.com', 'mock-password'));
      expect(find.text('E-mail ou mot de passe incorrect.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a confirmed account pattern can be used on the login screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    AppUser? draft;
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierDarkTheme(),
        builder: testLiquidStage,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                draft = await Navigator.of(context).push<AppUser>(
                  MaterialPageRoute(builder: (_) => const UserForm()),
                );
              },
              child: const Text('Ouvrir le formulaire'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir le formulaire'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test responsable');
    await tester.enterText(fields.at(1), 'test.operateur');
    await tester.enterText(fields.at(2), ' Test@Example.com ');
    expect(find.text('Mot de passe *'), findsOneWidget);
    await tester.tap(find.text('Schéma'));
    await tester.pumpAndSettle();
    expect(find.text('Mot de passe *'), findsNothing);

    Future<void> draw(Finder pad, List<int> points) async {
      final board = find
          .descendant(of: pad, matching: find.byType(CustomPaint))
          .first;
      await tester.ensureVisible(board);
      await tester.pumpAndSettle();
      final bounds = tester.getRect(board);
      Offset point(int index) =>
          bounds.topLeft +
          Offset(
            (index % 3 + .5) * bounds.width / 3,
            (index ~/ 3 + .5) * bounds.height / 3,
          );
      final gesture = await tester.startGesture(point(points.first));
      for (final index in points.skip(1)) {
        await gesture.moveTo(point(index));
      }
      await gesture.up();
      await tester.pumpAndSettle();
    }

    Future<void> save() async {
      final button = find.widgetWithText(FilledButton, 'Créer l’utilisateur');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    const pattern = [0, 3, 6, 7];
    final pads = find.byType(PatternPad);
    await draw(pads.first, pattern);
    await draw(pads.last, [0, 1, 2, 5]);
    await save();
    expect(
      find.text('Les deux schémas doivent être identiques.'),
      findsOneWidget,
    );
    expect(draft, isNull);
    await draw(pads.last, pattern);
    final managerRole = find.text('Responsable machine');
    await tester.ensureVisible(managerRole);
    await tester.tap(managerRole);
    await save();
    expect(draft?.email, 'test@example.com');
    expect(draft?.effectiveRole, UserRole.machineManager);
    expect(draft?.canManageProductionOrders, isTrue);
    expect(draft?.canAccess(AppPage.stock), isFalse);
    expect(securePasswordValidator(draft?.password), isNull);

    String? submitted;
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierDarkTheme(),
        builder: testLiquidStage,
        home: LoginPage(
          onLogin: (_, secret) async {
            submitted = secret;
            return const LoginResult.failure(LoginFailure.invalidCredentials);
          },
          onApprovedDeviceLogin: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Test@example.com');
    await tester.tap(find.text('Schéma'));
    await tester.pumpAndSettle();
    await draw(find.byType(PatternPad), pattern);
    final login = find.widgetWithText(FilledButton, 'Connexion');
    await tester.ensureVisible(login);
    await tester.tap(login);
    await tester.pumpAndSettle();
    expect(submitted, draft!.password);
    expect(tester.takeException(), isNull);
  });

  testWidgets('glass login gives the brand and form separate desktop space', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierDarkTheme(),
        builder: testLiquidStage,
        home: LoginPage(
          onLogin: (_, _) async =>
              const LoginResult.failure(LoginFailure.invalidCredentials),
          onApprovedDeviceLogin: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final brand = tester.getRect(find.text('FORAGE ZOUHOUR'));
    final email = tester.getRect(find.byType(TextField).first);
    expect(brand.height, lessThan(100));
    expect(brand.right, lessThan(email.left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Windows header and rail keep their actions when collapsed', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(960, 610));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final section = ValueNotifier(0);
    addTearDown(section.dispose);
    var openedReviews = false;
    var openedCategories = false;
    var openedDepots = false;
    var openedSearchResult = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: atelierTheme().copyWith(platform: TargetPlatform.windows),
        builder: testLiquidStage,
        home: ValueListenableBuilder(
          valueListenable: section,
          builder: (context, index, _) => dashboard(
            desktop: true,
            desktopSection: index,
            onNavigate: (value) => section.value = value,
            onActivity: () => openedReviews = true,
            onCategories: () => openedCategories = true,
            onDepots: () => openedDepots = true,
            searchItems: [
              (
                title: 'Tête DTH',
                detail: 'Produit',
                keywords: 'DTH-123',
                icon: Icons.inventory_2_outlined,
                open: () => openedSearchResult = true,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Bonjour, Youssef'), findsOneWidget);
    expect(find.text('Forage Zouhour'), findsOneWidget);
    expect(find.text('Rechercher un produit, une machine, …'), findsOneWidget);
    expect(find.text('Accès rapide'), findsOneWidget);
    final welcome = find.text('Suivez votre stock et vos opérations.');
    expect(
      tester.getTopLeft(welcome).dy -
          tester.getBottomLeft(find.byType(TextField)).dy,
      lessThan(135),
    );
    final overview = find.byKey(const ValueKey('atelier-overview'));
    expect(
      tester.getBottomLeft(welcome).dy,
      lessThan(tester.getTopLeft(overview).dy),
    );
    expect(find.byTooltip('Profil'), findsOneWidget);
    expect(find.text('Navigation'), findsOneWidget);
    expect(find.text('Administrateur'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('Rechercher dans l’atelier'), findsOneWidget);
    final search = find.widgetWithText(TextField, 'Nom ou référence');
    await tester.enterText(search, 'tete dth-123');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tête DTH'));
    await tester.pumpAndSettle();
    expect(openedSearchResult, isTrue);
    final account = find.byTooltip('Profil de Youssef');
    await tester.tap(account);
    await tester.pumpAndSettle();
    final profile = find.byType(SettingsPage);
    expect(profile, findsOneWidget);
    Navigator.of(tester.element(profile)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Réduire le menu'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Forage Zouhour'), findsNothing);
    expect(find.text('Vue générale'), findsNothing);
    expect(account, findsOneWidget);
    await tester.tap(find.byTooltip('Vue générale'));
    expect(section.value, 0);
    await tester.tap(find.byTooltip('Contrôles'));
    expect(openedReviews, isTrue);
    await tester.tap(find.byTooltip('Catégories'));
    await tester.tap(find.byTooltip('Dépôts'));
    expect(openedCategories, isTrue);
    expect(openedDepots, isTrue);
    await tester.tap(find.byTooltip('Stock'));
    await tester.pumpAndSettle();
    expect(section.value, 2);
    expect(
      find.descendant(
        of: find.byTooltip('Stock'),
        matching: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.selected == true,
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Agrandir le menu'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(find.text('Vue générale'), findsOneWidget);
    expect(find.text('Navigation'), findsOneWidget);
  });

  testWidgets('the photo field follows the theme and still opens the picker', (
    tester,
  ) async {
    var launches = 0;
    final mode = ValueNotifier(ThemeMode.light);
    addTearDown(mode.dispose);
    await tester.pumpWidget(
      ValueListenableBuilder<ThemeMode>(
        valueListenable: mode,
        builder: (context, mode, child) => MaterialApp(
          theme: atelierTheme(),
          darkTheme: atelierDarkTheme(),
          themeMode: mode,
          builder: testLiquidStage,
          home: FormShell(
            title: 'Nouveau produit',
            child: ImageInput(
              bytes: null,
              label: 'Photo du produit *',
              onTap: () => launches++,
            ),
          ),
        ),
      ),
    );
    final title = find.text('Photo du produit *');
    final hint = find.text('Touchez pour choisir une image');
    for (final theme in [atelierTheme(), atelierDarkTheme()]) {
      mode.value = theme.brightness == Brightness.dark
          ? ThemeMode.dark
          : ThemeMode.light;
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(title).style?.color,
        theme.colorScheme.onSurface,
      );
      expect(
        tester.widget<Text>(hint).style?.color,
        theme.colorScheme.onSurfaceVariant,
      );
      await tester.tap(title);
      await tester.pumpAndSettle();
    }
    expect(launches, 2);
    expect(tester.takeException(), isNull);
  });

  test('liquid bevel displaces pixels from the wallpaper', () async {
    final program = await ui.FragmentProgram.fromAsset(
      'shaders/atelier_liquid.frag',
    );
    final recorder = ui.PictureRecorder();
    Canvas(recorder)
      ..drawColor(Colors.black, BlendMode.src)
      ..drawRect(
        const Rect.fromLTWH(51, 0, 10, 64),
        Paint()..color = Colors.white,
      );
    final picture = recorder.endRecording();
    final texture = picture.toImageSync(128, 64);
    picture.dispose();

    Future<int> firstBrightPixel(double depth, {required bool dark}) async {
      final shader = program.fragmentShader();
      final floats = [
        64.0,
        64.0,
        32.0,
        0.0,
        128.0,
        64.0,
        0.0,
        0.0,
        0.0,
        14.0,
        depth,
        0.0,
        1.0,
        dark ? 1.0 : 0.0,
      ];
      for (final (index, value) in floats.indexed) {
        shader.setFloat(index, value);
      }
      shader.setImageSampler(0, texture);
      final recorder = ui.PictureRecorder();
      Canvas(
        recorder,
      ).drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..shader = shader);
      final frame = recorder.endRecording();
      final image = frame.toImageSync(64, 64);
      final pixels = (await image.toByteData())!;
      image.dispose();
      frame.dispose();
      shader.dispose();
      // Skip the specular rim so a reflection can't be mistaken for the stripe.
      return List.generate(24, (index) => index + 6).firstWhere(
        (x) => pixels.getUint8((32 * 64 + x) * 4 + 1) > 135,
        orElse: () => -1,
      );
    }

    try {
      for (final dark in [false, true]) {
        final flat = await firstBrightPixel(0, dark: dark);
        final refracted = await firstBrightPixel(1, dark: dark);
        expect(flat, inInclusiveRange(18, 20));
        expect(refracted, greaterThan(0));
        expect(refracted, lessThanOrEqualTo(flat - 3));
      }
    } finally {
      texture.dispose();
    }
  });

  if (previewDirectory.isNotEmpty) {
    testWidgets('bakes the two optical backdrop textures', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      const backdrop = Aura(child: SizedBox.expand());
      await capture(
        tester,
        atelierTheme(),
        backdrop,
        'atelier-wallpaper-light.png',
        pixelRatio: 1,
        useStage: false,
      );
      await capture(
        tester,
        atelierDarkTheme(),
        backdrop,
        'atelier-wallpaper-dark.png',
        pixelRatio: 1,
        useStage: false,
      );
    });

    testWidgets('renders the home dashboard for visual inspection', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.runAsync(() async {
        await ui.FragmentProgram.fromAsset('shaders/atelier_liquid.frag');
        final icons = FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
        await icons.load();
        final workspaceIcons =
            FontLoader('packages/phosphoricons_flutter/PhosphorRegular')
              ..addFont(
                rootBundle.load(
                  'packages/phosphoricons_flutter/lib/fonts/Phosphor.ttf',
                ),
              );
        await workspaceIcons.load();
        final selectedIcons =
            FontLoader('packages/phosphoricons_flutter/PhosphorFill')..addFont(
              rootBundle.load(
                'packages/phosphoricons_flutter/lib/fonts/Phosphor-Fill.ttf',
              ),
            );
        await selectedIcons.load();
        final manrope = FontLoader('Manrope')
          ..addFont(rootBundle.load('assets/fonts/Manrope.ttf'));
        await manrope.load();
        if (previewFont.isNotEmpty) {
          final loader = FontLoader('AtelierPreview')
            ..addFont(
              File(previewFont).readAsBytes().then(ByteData.sublistView),
            );
          await loader.load();
        }
      });
      final theme = atelierTheme(
        fontFamily: previewFont.isEmpty ? null : 'AtelierPreview',
      );
      final darkTheme = atelierDarkTheme(
        fontFamily: previewFont.isEmpty ? null : 'AtelierPreview',
      );

      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        for (final (appearance, suffix) in [
          (theme, ''),
          (darkTheme, '-dark'),
        ]) {
          final mobile = appearance.copyWith(platform: platform);
          await capture(
            tester,
            mobile,
            dashboard(),
            'forage-${platform.name}-dashboard$suffix.png',
          );
          await capture(
            tester,
            mobile,
            LoginPage(
              onLogin: (_, _) async =>
                  const LoginResult.failure(LoginFailure.invalidCredentials),
              onApprovedDeviceLogin: (_) async {},
            ),
            'forage-${platform.name}-login$suffix.png',
          );
        }
      }
      tester.view.physicalSize = const Size(1678, 896);
      await capture(
        tester,
        theme,
        dashboard(
          desktop: true,
          onActivity: () {},
          onCategories: () {},
          onDepots: () {},
        ),
        'forage-windows-dashboard.png',
      );
      await capture(
        tester,
        darkTheme,
        dashboard(
          desktop: true,
          onActivity: () {},
          onCategories: () {},
          onDepots: () {},
        ),
        'forage-windows-dashboard-dark.png',
      );
      await capture(
        tester,
        darkTheme.copyWith(platform: TargetPlatform.windows),
        dashboard(
          desktop: true,
          onActivity: () {},
          onCategories: () {},
          onDepots: () {},
        ),
        'forage-windows-dashboard-compact-dark.png',
        prepare: () async {
          await tester.tap(find.byTooltip('Réduire le menu'));
          await tester.pumpAndSettle();
        },
      );
      for (final (appearance, suffix) in [(theme, ''), (darkTheme, '-dark')]) {
        await capture(
          tester,
          appearance.copyWith(platform: TargetPlatform.windows),
          LoginPage(
            onLogin: (_, _) async =>
                const LoginResult.failure(LoginFailure.invalidCredentials),
            onApprovedDeviceLogin: (_) async {},
          ),
          'forage-windows-login$suffix.png',
        );
        await capture(
          tester,
          appearance.copyWith(platform: TargetPlatform.windows),
          dashboard(desktop: true, onRenameProfile: (_) async {}),
          'forage-windows-settings$suffix.png',
          prepare: () async {
            await tester.tap(find.byTooltip('Profil'));
          },
        );
      }
      await capture(
        tester,
        darkTheme,
        FormShell(
          title: 'Nouveau produit',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ImageInput(
                bytes: null,
                label: 'Photo du produit *',
                onTap: () {},
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () {},
                child: const Text('Enregistrer le produit'),
              ),
            ],
          ),
        ),
        'forage-photo-field-dark.png',
      );
      final productForm = ProductForm(
        kind: ProductKind.diameter,
        catalogType: CatalogProductType.drillBit,
        depots: const [],
        categories: [
          ProductCategory(
            id: 'forets',
            name: 'Forets',
            productIds: const [],
            image: Uint8List(0),
            models: const [ProductModel(id: 'dth', name: 'DTH')],
          ),
        ],
      );
      await capture(
        tester,
        darkTheme,
        productForm,
        'ajouter-produit-windows.png',
      );
      tester.view.physicalSize = const Size(390, 844);
      await capture(tester, theme, productForm, 'ajouter-produit-mobile.png');
    });
  }
}

Widget testLiquidStage(BuildContext context, Widget? child) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return ForageAppearanceScope(
    appearance: dark ? ForageAppearance.dark : ForageAppearance.light,
    onChanged: (_) {},
    child: AtelierLiquidStage(dark: dark, child: child!),
  );
}

Widget dashboard({
  VoidCallback? onCategories,
  VoidCallback? onDepots,
  VoidCallback? onAnalytics,
  VoidCallback? onActivity,
  VoidCallback? onExport,
  ValueChanged<int>? onNavigate,
  bool desktop = false,
  int desktopSection = 0,
  List<WorkspaceSearchItem> searchItems = const [],
  Future<void> Function(String)? onRenameProfile,
}) {
  final user = AppUser(
    id: 'preview',
    username: 'youssef',
    password: '',
    fullName: 'Youssef',
    admin: true,
  );
  final page = DashboardPage(
    user: user,
    onDepots: onDepots,
    machineCount: 6,
    pendingReviews: 2,
    onProducts: () {},
    onStock: () {},
    onMachines: () {},
    onTeam: () {},
    onValidation: () {},
    onCategories: onCategories ?? () {},
    onReviews: () {},
  );
  if (desktop) {
    return Scaffold(
      body: Aura(
        child: WindowsWorkspaceShell(
          title: AppPage.values[desktopSection].label,
          user: user,
          section: desktopSection,
          onSectionChanged: onNavigate ?? (_) {},
          onLogout: () {},
          onOpenTeam: () {},
          onOpenBackups: () {},
          onOpenAnalytics: onAnalytics ?? () {},
          onOpenReviews: onActivity,
          onOpenCategories: onCategories,
          onOpenDepots: onDepots,
          canAccessAnalytics: true,
          canExport: true,
          onOpenExport: () {},
          onOpenDeveloper: () {},
          searchItems: searchItems,
          onRenameProfile: onRenameProfile,
          child: page,
        ),
      ),
    );
  }
  return Scaffold(
    extendBody: true,
    body: Aura(
      child: SafeArea(
        child: Column(
          children: [
            AppHeader(
              title: 'Accueil',
              user: user,
              onLogout: () {},
              onOpenTeam: () {},
              onOpenBackups: () {},
              onOpenAnalytics: onAnalytics ?? () {},
              onOpenActivity: onActivity ?? () {},
              canAccessAnalytics: true,
              canExport: true,
              onOpenExport: onExport ?? () {},
              onRenameProfile: onRenameProfile,
            ),
            Expanded(child: page),
          ],
        ),
      ),
    ),
    bottomNavigationBar: MobileGlassNavigation(
      index: 0,
      showTeam: true,
      onTap: onNavigate ?? (_) {},
    ),
  );
}

Future<void> capture(
  WidgetTester tester,
  ThemeData theme,
  Widget screen,
  String file, {
  double pixelRatio = 1.5,
  bool useStage = true,
  Future<void> Function()? prepare,
}) async {
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme,
        builder: useStage ? testLiquidStage : null,
        home: screen,
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  if (screen is LoginPage) {
    final loginContext = tester.element(find.byType(LoginPage));
    await tester.runAsync(() async {
      await Future.wait([
        precacheImage(
          const AssetImage('assets/app_logo_dark.png'),
          loginContext,
        ),
        precacheImage(
          AssetImage(
            theme.brightness == Brightness.dark
                ? 'assets/forage-login-drill.jpg'
                : 'assets/forage-login-daylight.jpg',
          ),
          loginContext,
        ),
      ]);
    });
    await tester.pumpAndSettle();
  }
  if (prepare != null) {
    await prepare();
    await tester.pumpAndSettle();
  }
  expect(tester.takeException(), isNull);
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$previewDirectory/$file').writeAsBytes(
        bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } finally {
      image.dispose();
    }
  });
}
