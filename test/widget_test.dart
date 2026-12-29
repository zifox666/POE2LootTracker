import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:poe2_loot_tracker/app_controller.dart';
import 'package:poe2_loot_tracker/app_theme.dart';
import 'package:poe2_loot_tracker/app_version.dart';
import 'package:poe2_loot_tracker/dialogs.dart';
import 'package:poe2_loot_tracker/l10n/app_localizations.dart';
import 'package:poe2_loot_tracker/screens/main_shell.dart';
import 'package:poe2_loot_tracker/screens/settings_tab.dart';
import 'package:poe2_loot_tracker/update_service.dart';

void main() {
  testWidgets('shows all localized product tabs', (tester) async {
    final controller = AppController(startHost: false);
    final theme = buildForuiTheme(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        theme: theme.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: theme,
          platform: FPlatformVariant.macOS,
          child: child!,
        ),
        home: MainShell(
          controller: controller,
          onShowOverlay: () {},
          onShowRecentLoot: () {},
          onNewSession: () {},
          onCloseWindow: () {},
          onResetDatabase: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('掉落统计'), findsWidgets);
    expect(find.text('组队'), findsOneWidget);
    expect(find.text('市场价格'), findsOneWidget);
    expect(find.text('成本设置'), findsOneWidget);
    expect(find.text('设置'), findsWidgets);
    expect(find.text('当前成本'), findsOneWidget);
    await tester.tap(find.text('组队'));
    await tester.pumpAndSettle();
    expect(find.text('创建队伍'), findsOneWidget);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    await tester.tap(find.text('地图与碑牌'));
    await tester.pumpAndSettle();
    expect(find.text('地图标价'), findsWidgets);
    expect(find.text('制作建议'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('成本设置'));
    await tester.pumpAndSettle();
    expect(find.text('添加成本'), findsOneWidget);
    expect(find.text('暂无成本设置'), findsOneWidget);
    await tester.tap(find.text('添加成本'));
    await tester.pumpAndSettle();
    expect(find.text('默认成本'), findsWidgets);
    await tester.tap(find.text('选择地图'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Iron Citadel');
    await tester.pumpAndSettle();
    expect(find.text('钢铁城塞'), findsOneWidget);
    expect(find.text('鋼鐵城塞 · The Iron Citadel'), findsOneWidget);
    await tester.tap(find.text('钢铁城塞'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用').last);
    await tester.pumpAndSettle();
    expect(find.text('钢铁城塞'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('settings categories, search, and update controls work', (
    tester,
  ) async {
    final controller = AppController(
      startHost: false,
      updateService: UpdateService(installedEdition: true),
    );
    final theme = buildForuiTheme(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        theme: theme.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: theme,
          platform: FPlatformVariant.macOS,
          child: child!,
        ),
        home: Scaffold(
          body: SettingsTab(
            controller: controller,
            onShowOverlay: () {},
            onShowRecentLoot: () {},
            onNewSession: () {},
            onResetDatabase: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('搜索设置'), findsOneWidget);
    expect(find.text('常规'), findsWidgets);

    expect(find.text('人民币价格来源'), findsOneWidget);
    expect(find.text('价格服务器'), findsNothing);
    expect(find.text('API Key'), findsNothing);

    controller.applyForwardedState({
      'settings': <String, dynamic>{
        ...controller.settings,
        'rmbPriceSource': 'custom',
        'customRmbPriceUrl': 'https://prices.example.com',
        'customRmbPriceApiKey': 'secret',
      },
    });
    await tester.tap(find.text('常规').first);
    await tester.pumpAndSettle();
    expect(find.text('价格服务器'), findsOneWidget);
    expect(find.text('API Key'), findsOneWidget);

    await tester.tap(find.text('拾取通知').first);
    await tester.pumpAndSettle();
    expect(find.text('最多显示条数'), findsOneWidget);
    expect(find.text('显示时长'), findsOneWidget);
    expect(find.text('预览拾取通知'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '毛玻璃');
    await tester.pumpAndSettle();
    expect(find.text('搜索结果'), findsOneWidget);
    expect(find.text('毛玻璃（实验功能）'), findsOneWidget);

    await tester.tap(find.text('更新').first);
    await tester.pumpAndSettle();
    expect(find.text('软件更新'), findsOneWidget);
    expect(find.text('CDN（推荐）'), findsOneWidget);
    expect(find.text('当前版本 $appVersionFull'), findsOneWidget);
    expect(find.text('检查更新'), findsWidgets);
    expect(find.text('强制覆盖更新'), findsOneWidget);
    controller.dispose();
  });

  testWidgets('offers an automatically discovered update on the main UI', (
    tester,
  ) async {
    final theme = buildForuiTheme(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        theme: theme.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: theme,
          platform: FPlatformVariant.macOS,
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmUpdateAvailable(context, version: '1.2.0'),
            child: const Text('show'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show'));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本'), findsOneWidget);
    expect(find.text('新版本 1.2.0 已可用。现在下载并打开安装程序吗？'), findsOneWidget);
    expect(find.text('稍后'), findsOneWidget);
    expect(find.text('下载并安装'), findsOneWidget);
  });

  testWidgets('portable updates direct the user to the release page', (
    tester,
  ) async {
    final theme = buildForuiTheme(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        theme: theme.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: theme,
          platform: FPlatformVariant.macOS,
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmUpdateAvailable(
              context,
              version: '1.2.0',
              installedEdition: false,
            ),
            child: const Text('show portable update'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show portable update'));
    await tester.pumpAndSettle();

    expect(
      find.text('新版本 1.2.0 已可用。是否打开 GitHub Release 页面下载便携版？'),
      findsOneWidget,
    );
    expect(find.text('打开下载页面'), findsOneWidget);
  });

  testWidgets('shows download progress after accepting the startup update', (
    tester,
  ) async {
    final updateService = _ProgressUpdateService();
    final controller =
        AppController(startHost: false, updateService: updateService)
          ..availableUpdate = _testRelease
          ..updatePhase = UpdatePhase.available;
    final theme = buildForuiTheme(true);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        theme: theme.toApproximateMaterialTheme(),
        builder: (context, child) => FTheme(
          data: theme,
          platform: FPlatformVariant.macOS,
          child: child!,
        ),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showUpdateProgress(context, controller: controller),
            child: const Text('show progress'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('show progress'));
    await tester.pump();
    await updateService.started.future;
    await tester.pump();

    expect(find.text('正在下载更新… 50%'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      .5,
    );

    updateService.finish.complete();
    await tester.pumpAndSettle();
    expect(find.text('更新失败：test failure'), findsOneWidget);
    controller.dispose();
  });
}

final _testRelease = UpdateRelease(
  version: '1.2.0',
  tag: 'v1.2.0',
  installerUrl: Uri.parse('https://example.test/release-setup.exe'),
  checksumUrl: Uri.parse('https://example.test/release-setup.exe.sha256'),
  releasePage: Uri.parse('https://example.test/release'),
  notes: '',
);

class _ProgressUpdateService extends UpdateService {
  _ProgressUpdateService() : super(installedEdition: true);

  final started = Completer<void>();
  final finish = Completer<void>();

  @override
  Future<void> downloadAndLaunch(
    UpdateRelease release, {
    String source = 'cdn',
    String customCdn = '',
    void Function(int received, int total)? onProgress,
  }) async {
    onProgress?.call(50, 100);
    started.complete();
    await finish.future;
    throw const UpdateException('test failure');
  }
}
