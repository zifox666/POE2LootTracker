import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import '../app_theme.dart';
import '../l10n/app_localizations.dart';
import '../party_controller.dart';
import '../party_service.dart';
import 'common.dart';

/// Opens the party dialog; shows the code and the number of members while in a party.
class PartyButton extends StatelessWidget {
  const PartyButton({required this.party, super.key});
  final PartyController party;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: party,
    builder: (context, _) {
      final online = party.members.where((member) => member.online).length;
      return FButton(
        onPress: () => showDialog<void>(
          context: context,
          builder: (_) => _PartyDialog(party: party),
        ),
        variant: FButtonVariant.outline,
        mainAxisSize: MainAxisSize.min,
        prefix: AppSvg(
          'party',
          size: 16,
          color: !party.active
              ? null
              : party.error == null
              ? tradingGreen
              : tradingRed,
        ),
        child: Text(
          party.active
              ? '${party.code} · $online'
              : AppLocalizations.of(context).party,
        ),
      );
    },
  );
}

String? _errorText(AppLocalizations l, String? code) => switch (code) {
  null => null,
  'party_not_found' => l.partyErrorNotFound,
  'party_full' => l.partyErrorFull,
  'rate_limited' => l.partyErrorRateLimited,
  _ => l.partyErrorConnection,
};

class _PartyDialog extends StatefulWidget {
  const _PartyDialog({required this.party});
  final PartyController party;
  @override
  State<_PartyDialog> createState() => _PartyDialogState();
}

class _PartyDialogState extends State<_PartyDialog> {
  final code = TextEditingController();

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final party = widget.party;
    return ListenableBuilder(
      listenable: Listenable.merge([party, code]),
      builder: (context, _) {
        final error = _errorText(l, party.error);
        return AlertDialog(
          backgroundColor: context.colors.card,
          title: Text(l.party),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (party.active)
                  ..._members(context, l, party)
                else
                  ..._entry(context, l, party),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error, style: const TextStyle(color: tradingRed)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  List<Widget> _entry(
    BuildContext context,
    AppLocalizations l,
    PartyController party,
  ) {
    final canJoin = !party.busy && code.text.length == partyCodeLength;
    void join() => party.join(code.text);
    return [
      TextField(
        controller: code,
        autofocus: true,
        inputFormatters: [_CodeFormatter()],
        onSubmitted: canJoin ? (_) => join() : null,
        style: context.numberStyle.copyWith(fontSize: 20, letterSpacing: 6),
        decoration: InputDecoration(isDense: true, labelText: l.partyCode),
      ),
      const SizedBox(height: 16),
      FButton(onPress: canJoin ? join : null, child: Text(l.joinParty)),
      const SizedBox(height: 10),
      FButton(
        onPress: party.busy ? null : party.create,
        variant: FButtonVariant.outline,
        child: Text(l.createParty),
      ),
    ];
  }

  List<Widget> _members(
    BuildContext context,
    AppLocalizations l,
    PartyController party,
  ) => [
    Row(
      children: [
        Expanded(
          child: SelectableText(
            party.code ?? '',
            style: context.numberStyle.copyWith(
              fontSize: 26,
              fontWeight: FontWeight.w600,
              letterSpacing: 5,
              color: brandYellow,
            ),
          ),
        ),
        IconButton(
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: party.code ?? '')),
          icon: const AppSvg('copy', size: 16),
        ),
      ],
    ),
    const SizedBox(height: 10),
    for (final member in party.members)
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: member.online
                    ? tradingGreen
                    : context.colors.mutedForeground,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                member.id == party.self
                    ? '${member.name} (${l.partyYou})'
                    : member.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (member.host)
              Text(
                l.partyHost,
                style: const TextStyle(fontSize: 12, color: brandYellow),
              ),
          ],
        ),
      ),
    const SizedBox(height: 14),
    FButton(
      onPress: party.leave,
      variant: FButtonVariant.outline,
      child: Text(l.leaveParty),
    ),
  ];
}

/// Upper-cases a typed or pasted code and drops everything that cannot be part of one.
class _CodeFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final letters = newValue.text
        .toUpperCase()
        .split('')
        .where(partyCodeAlphabet.contains)
        .take(partyCodeLength)
        .join();
    if (letters == newValue.text) return newValue;
    return TextEditingValue(
      text: letters,
      selection: TextSelection.collapsed(offset: letters.length),
    );
  }
}
