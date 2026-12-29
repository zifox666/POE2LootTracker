import 'package:flutter/material.dart';
import 'package:forui/forui.dart';

import '../app_theme.dart';
import 'common.dart';

// Labelled rows shared by the settings page and the pages with settings of their own.

Widget settingGroup(
  BuildContext context,
  String title,
  List<Widget> children,
) => Padding(
  padding: const EdgeInsets.only(bottom: 16),
  child: AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [SectionTitle(title), const SizedBox(height: 8), ...children],
    ),
  ),
);

Widget settingSubheading(BuildContext context, String label) => Padding(
  padding: const EdgeInsets.only(top: 14, bottom: 4),
  child: Text(
    label,
    style: TextStyle(
      color: context.colors.mutedForeground,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    ),
  ),
);

Widget settingToggle(
  BuildContext context,
  String label,
  bool value,
  ValueChanged<bool> onChanged,
) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 9),
  child: Row(
    children: [
      Expanded(child: Text(label)),
      FSwitch(value: value, onChange: onChanged),
    ],
  ),
);

Widget settingChoice(
  BuildContext context,
  String label,
  String value,
  Map<String, String> choices,
  ValueChanged<String> onChanged,
) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 8),
  child: Row(
    children: [
      Expanded(child: Text(label)),
      SizedBox(
        width: 260,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: context.colors.background,
            border: Border.all(color: context.colors.border),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: choices.containsKey(value) ? value : choices.keys.first,
              isExpanded: true,
              dropdownColor: context.colors.card,
              icon: const AppSvg('chevron_down', size: 16),
              items: choices.entries
                  .map(
                    (entry) => DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                  )
                  .toList(),
              onChanged: (next) {
                if (next != null) onChanged(next);
              },
            ),
          ),
        ),
      ),
    ],
  ),
);
