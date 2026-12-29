import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../l10n/app_localizations.dart';
import '../widgets/setting_rows.dart';

/// Switches and limits of the price labels on waystones and tablets.
class MapPricingTab extends StatelessWidget {
  const MapPricingTab({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final settings = controller.settings;
    final waystoneFrom = [
      for (final value
          in settings['waystonePriceFrom'] as List? ??
              defaultSettings['waystonePriceFrom'] as List)
        (value as num).toInt(),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 32),
      children: [
        settingGroup(context, l.priceWaystones, [
          settingToggle(
            context,
            l.priceWaystones,
            settings['priceWaystones'] as bool? ?? true,
            (value) => controller.updateSettings({'priceWaystones': value}),
          ),
          settingSubheading(context, l.waystoneCountsFrom),
          for (final (index, label) in [
            (2, l.waystoneItemRarity),
            (3, l.waystonePackSize),
            (1, l.waystoneMonsterRarity),
            (0, l.waystoneEffectiveness),
            (4, l.waystoneDropChance),
          ])
            settingChoice(
              context,
              label,
              '${waystoneFrom[index]}',
              {
                for (
                  var value = 0;
                  value <= (index == 4 ? 300 : 120);
                  value += 10
                )
                  '$value': '$value%',
              },
              (value) => controller.updateSettings({
                'waystonePriceFrom': [...waystoneFrom]
                  ..[index] = int.parse(value),
              }),
            ),
        ]),
        settingGroup(context, l.priceTablets, [
          settingToggle(
            context,
            l.priceTablets,
            settings['priceTablets'] as bool? ?? true,
            (value) => controller.updateSettings({'priceTablets': value}),
          ),
          settingToggle(
            context,
            l.craftAdvice,
            settings['showCraftAdvice'] as bool? ?? true,
            (value) => controller.updateSettings({'showCraftAdvice': value}),
          ),
          settingChoice(
            context,
            l.craftMinProfit,
            '${(settings['craftMinProfit'] as num? ?? .5).toDouble()}',
            {
              for (final value in const [0, .5, 1, 2, 3, 5, 10, 20])
                '${value.toDouble()}': '$value C',
            },
            (value) => controller.updateSettings({
              'craftMinProfit': double.parse(value),
            }),
          ),
        ]),
        settingGroup(context, l.slotJunk, [
          settingChoice(
            context,
            l.junkBelow,
            '${(settings['junkBelowChaos'] as num? ?? 1).toDouble()}',
            {
              for (final value in const [0, .5, 1, 2, 3, 5, 10, 20, 50])
                '${value.toDouble()}': '$value C',
            },
            (value) => controller.updateSettings({
              'junkBelowChaos': double.parse(value),
            }),
          ),
        ]),
      ],
    );
  }
}
