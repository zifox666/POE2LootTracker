import 'dart:async';
import 'dart:math' as math;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:forui/forui.dart';
import 'package:window_manager/window_manager.dart';

import 'app_theme.dart';
import 'l10n/app_localizations.dart';
import 'overlay_interaction.dart';

/// Price labels the tracker host computed for the waystones and tablets on screen.
///
/// Every position is in physical pixels, relative to the game's client area.
class SlotPrices {
  const SlotPrices({
    this.area,
    this.items = const [],
    this.detail,
    this.language = 'en',
  });

  factory SlotPrices.fromJson(Map<String, dynamic> json) {
    final area = _map(json['area']);
    final detail = _map(json['detail']);
    return SlotPrices(
      area: area == null
          ? null
          : Rect.fromLTWH(
              _number(area['x']),
              _number(area['y']),
              _number(area['width']),
              _number(area['height']),
            ),
      items: [
        for (final item in json['items'] as List? ?? const [])
          SlotLabel.fromJson((item as Map).cast<String, dynamic>()),
      ],
      detail: detail == null ? null : SlotDetail.fromJson(detail),
      language: json['language']?.toString() ?? 'en',
    );
  }

  final Rect? area;
  final List<SlotLabel> items;
  final SlotDetail? detail;
  final String language;
}

class SlotLabel {
  const SlotLabel({
    required this.rect,
    this.price,
    this.tier = 0,
    this.junk = false,
    this.step,
    this.clicks = 0,
  });

  factory SlotLabel.fromJson(Map<String, dynamic> json) => SlotLabel(
    rect: Rect.fromLTWH(
      _number(json['x']),
      _number(json['y']),
      _number(json['width']),
      _number(json['height']),
    ),
    price: json['price'] as String?,
    tier: _number(json['tier']).toInt(),
    junk: json['junk'] == true,
    step: json['step'] as String?,
    clicks: _number(json['clicks']).toInt(),
  );

  final Rect rect;
  final String? price;
  final int tier;
  final bool junk;
  final String? step;
  final int clicks;
}

class SlotDetail {
  const SlotDetail({
    required this.title,
    this.price,
    this.lines = const [],
    this.step,
    this.clicks = 0,
    this.now,
    this.after,
    this.cost,
    this.waystoneTotal,
    this.tabletTotal,
    this.profit,
  });

  factory SlotDetail.fromJson(Map<String, dynamic> json) => SlotDetail(
    title: json['title']?.toString() ?? '',
    price: json['price'] as String?,
    lines: [
      for (final line in json['lines'] as List? ?? const [])
        SlotDetailLine.fromJson((line as Map).cast<String, dynamic>()),
    ],
    step: json['step'] as String?,
    clicks: _number(json['clicks']).toInt(),
    now: json['now'] as String?,
    after: json['after'] as String?,
    cost: json['cost'] as String?,
    waystoneTotal: json['waystoneTotal'] as String?,
    tabletTotal: json['tabletTotal'] as String?,
    profit: json['profit'] as String?,
  );

  final String title;
  final String? price;
  final List<SlotDetailLine> lines;
  final String? step;
  final int clicks;
  final String? now;
  final String? after;
  final String? cost;
  final String? waystoneTotal;
  final String? tabletTotal;
  final String? profit;
}

class SlotDetailLine {
  const SlotDetailLine({
    this.text,
    this.property,
    this.value = 0,
    this.from = 0,
    this.price,
    this.counts = false,
  });

  factory SlotDetailLine.fromJson(Map<String, dynamic> json) => SlotDetailLine(
    text: json['text'] as String?,
    property: json['property'] as String?,
    value: _number(json['value']).toInt(),
    from: _number(json['from']).toInt(),
    price: json['price'] as String?,
    counts: json['counts'] == true,
  );

  final String? text;
  final String? property;
  final int value;
  final int from;
  final String? price;
  final bool counts;
}

Map<String, dynamic>? _map(dynamic value) =>
    value is Map ? value.cast<String, dynamic>() : null;

double _number(dynamic value) => (value as num?)?.toDouble() ?? 0;

String craftStepShort(AppLocalizations l, String step) => switch (step) {
  'transmute' => l.craftTransmuteShort,
  'augment' => l.craftAugmentShort,
  'alchemy' => l.craftAlchemyShort,
  'regalExalt' => l.craftRegalExaltShort,
  'exalt' => l.craftExaltShort,
  'chaos' => l.craftChaosShort,
  _ => l.craftSell,
};

String craftStepName(AppLocalizations l, String step) => switch (step) {
  'transmute' => l.craftTransmute,
  'augment' => l.craftAugment,
  'alchemy' => l.craftAlchemy,
  'regalExalt' => l.craftRegalExalt,
  'exalt' => l.craftExalt,
  'chaos' => l.craftChaos,
  _ => l.craftSell,
};

String waystonePropertyName(AppLocalizations l, String property) =>
    switch (property) {
      'effectiveness' => l.waystoneEffectiveness,
      'monsterRarity' => l.waystoneMonsterRarity,
      'itemRarity' => l.waystoneItemRarity,
      'packSize' => l.waystonePackSize,
      'dropChance' => l.waystoneDropChance,
      'plain' => l.waystonePlain,
      'corrupted' => l.waystoneCorrupted,
      _ => property,
    };

Color _stepColor(String step) => switch (step) {
  'transmute' => const Color(0xFF73A6FF),
  'augment' => const Color(0xFF59D9F2),
  'alchemy' => const Color(0xFFFFD94D),
  'regalExalt' => const Color(0xFFFFA640),
  'exalt' => const Color(0xFFF2F2CC),
  'chaos' => const Color(0xFFFF7366),
  _ => const Color(0xFF59F266),
};

const _priceColors = [
  Color(0xFFBFBFBF),
  Color(0xFF99E6FF),
  Color(0xFFFFF273),
  Color(0xFFFFB333),
  Color(0xFFFF66D9),
];

Future<void> configureSlotPricesWindow() async {
  const options = WindowOptions(
    size: Size(400, 300),
    backgroundColor: Colors.transparent,
    skipTaskbar: true,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: false,
    alwaysOnTop: true,
  );
  try {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(options, () async {
      await windowManager.setAsFrameless();
      await windowManager.setHasShadow(false);
      await windowManager.setResizable(false);
      await windowManager.setTitle('POE2LootTracker - Slot Prices');
      await windowManager.setPreventClose(true);
    });
  } catch (error) {
    debugPrint('slot prices: window configuration failed: $error');
  }
}

/// The click-through window that lies exactly over the game's client area.
class SlotPricesApplication extends StatefulWidget {
  const SlotPricesApplication({required this.currentWindow, super.key});

  final WindowController currentWindow;

  @override
  State<SlotPricesApplication> createState() => _SlotPricesApplicationState();
}

class _SlotPricesApplicationState extends State<SlotPricesApplication> {
  static const interaction = OverlayInteraction();
  SlotPrices prices = const SlotPrices();
  Rect? placed;

  @override
  void initState() {
    super.initState();
    widget.currentWindow.setWindowMethodHandler((call) async {
      if (call.method != 'slotPrices' || call.arguments is! Map) return null;
      await _apply(
        SlotPrices.fromJson((call.arguments as Map).cast<String, dynamic>()),
      );
      return true;
    });
  }

  /// The owner sends one update at a time and waits for this to finish.
  Future<void> _apply(SlotPrices next) async {
    final area = next.area;
    setState(() => prices = next);
    if (area == null) {
      if (placed == null) return;
      // Clear the labels first, so the next show does not flash the old ones.
      await WidgetsBinding.instance.endOfFrame.timeout(
        const Duration(milliseconds: 150),
        onTimeout: () {},
      );
      await interaction.hideWindow();
      placed = null;
      return;
    }
    if (area == placed) return;
    await interaction.placeOver(area);
    placed = area;
  }

  @override
  Widget build(BuildContext context) {
    final theme = buildForuiTheme(true);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: Locale(prices.language),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...FLocalizations.localizationsDelegates,
      ],
      color: Colors.transparent,
      theme: theme.toApproximateMaterialTheme().copyWith(
        scaffoldBackgroundColor: Colors.transparent,
      ),
      builder: (context, child) =>
          FTheme(data: theme, platform: FPlatformVariant.macOS, child: child!),
      home: Scaffold(
        backgroundColor: Colors.transparent,
        body: SlotPricesSurface(prices: prices),
      ),
    );
  }
}

class SlotPricesSurface extends StatelessWidget {
  const SlotPricesSurface({required this.prices, super.key});

  final SlotPrices prices;

  @override
  Widget build(BuildContext context) {
    final area = prices.area;
    if (area == null) return const SizedBox.expand();
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final detail = prices.detail;
    // Sizes are chosen for a 1080p game and grow with it.
    final scale = math.max(.75, area.height / 1080) / pixelRatio;
    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _SlotLabelPainter(
              prices: prices,
              l: AppLocalizations.of(context),
              style: DefaultTextStyle.of(context).style,
              pixelRatio: pixelRatio,
            ),
          ),
        ),
        if (detail != null)
          Positioned(
            left: area.width * .42 / pixelRatio,
            top: 120 * scale,
            child: SlotDetailPanel(detail: detail, scale: scale),
          ),
      ],
    );
  }
}

class _SlotLabelPainter extends CustomPainter {
  const _SlotLabelPainter({
    required this.prices,
    required this.l,
    required this.style,
    required this.pixelRatio,
  });

  final SlotPrices prices;
  final AppLocalizations l;
  final TextStyle style;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(1 / pixelRatio);
    for (final item in prices.items) {
      final price = item.price;
      if (price != null) {
        _badge(
          canvas,
          item.rect,
          price,
          _priceColors[item.tier.clamp(0, _priceColors.length - 1)],
          const Color(0xE0080808),
          .45,
          bottom: true,
        );
      } else if (item.junk) {
        _badge(
          canvas,
          item.rect,
          l.slotJunk,
          Colors.white,
          const Color(0xE0801A1A),
          .45,
          bottom: true,
        );
      }
      final step = item.step;
      if (step != null) {
        _badge(
          canvas,
          item.rect,
          '${craftStepShort(l, step)}${item.clicks > 1 ? item.clicks : ''}',
          const Color(0xFF0D0D0D),
          _stepColor(step),
          .4,
          bottom: false,
        );
      }
    }
  }

  /// A bar over the whole bottom of the slot, or a tag in its top left corner.
  void _badge(
    Canvas canvas,
    Rect slot,
    String text,
    Color color,
    Color fill,
    double height, {
    required bool bottom,
  }) {
    TextPainter layout(double fontSize) => TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          height: 1.1,
          letterSpacing: 0,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    var fontSize = (slot.height * height).clamp(13, 44).toDouble();
    var painter = layout(fontSize);
    final room = math.max(1.0, slot.width - 10);
    if (painter.width > room) {
      fontSize *= room / painter.width;
      painter.dispose();
      painter = layout(fontSize);
    }
    final box = Size(
      bottom ? slot.width - 2 : painter.width + 8,
      painter.height + 2,
    );
    final origin =
        slot.topLeft + Offset(1, bottom ? slot.height - box.height - 1 : 1);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        origin & box,
        bottom ? Radius.zero : const Radius.circular(3),
      ),
      Paint()..color = fill,
    );
    painter.paint(
      canvas,
      origin +
          Offset(
            (box.width - painter.width) / 2,
            (box.height - painter.height) / 2,
          ),
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_SlotLabelPainter old) =>
      old.prices != prices ||
      old.l != l ||
      old.style != style ||
      old.pixelRatio != pixelRatio;
}

/// Everything known about the item under the cursor.
class SlotDetailPanel extends StatelessWidget {
  const SlotDetailPanel({required this.detail, this.scale = 1, super.key});

  static const _muted = Color(0xFF9A9A9A);
  static const _good = Color(0xFF59F266);

  final SlotDetail detail;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final step = detail.step;
    final totals = [
      (l.waystoneTotalValue, detail.waystoneTotal),
      (l.tabletTotalValue, detail.tabletTotal),
      (l.craftExpectedProfit, detail.profit),
    ].where((row) => row.$2 != null);
    return Container(
      constraints: BoxConstraints(minWidth: 260 * scale, maxWidth: 460 * scale),
      padding: EdgeInsets.all(12 * scale),
      decoration: BoxDecoration(
        color: const Color(0xE6101114),
        borderRadius: BorderRadius.circular(6 * scale),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          fontSize: 17 * scale,
          height: 1.4,
          color: Colors.white,
        ),
        child: IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _row(detail.title, detail.price, bold: true),
              if (step != null)
                Text(
                  '${craftStepName(l, step)}'
                  '${detail.clicks > 1 ? ' ×${detail.clicks}' : ''}',
                  style: TextStyle(
                    color: _stepColor(step),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              for (final line in detail.lines)
                _row(
                  _lineText(l, line),
                  line.price ?? (line.from > 0 ? '≥${line.from}%' : null),
                  color: line.counts ? _good : _muted,
                ),
              if (detail.now != null) _row(l.craftSellsNow, detail.now),
              if (detail.after != null) _row(l.craftSellsAfter, detail.after),
              if (detail.cost != null) _row(l.craftOrbCost, detail.cost),
              if (totals.isNotEmpty) Divider(height: 12 * scale),
              for (final (label, value) in totals) _row(label, value),
            ],
          ),
        ),
      ),
    );
  }

  static String _lineText(AppLocalizations l, SlotDetailLine line) {
    final property = line.property;
    if (property == null) return line.text ?? '';
    final name = waystonePropertyName(l, property);
    // The corruption rows compare two prices and have no value of their own.
    return line.price != null ? name : '$name ${line.value}%';
  }

  Widget _row(String label, String? value, {Color? color, bool bold = false}) {
    final style = TextStyle(
      color: color,
      fontWeight: bold ? FontWeight.w700 : null,
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(label, style: style)),
        if (value != null) ...[
          SizedBox(width: 18 * scale),
          Text(value, style: style),
        ],
      ],
    );
  }
}
