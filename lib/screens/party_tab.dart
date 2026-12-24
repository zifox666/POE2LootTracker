import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:forui/forui.dart';

import '../app_controller.dart';
import '../app_theme.dart';
import '../dialogs.dart';
import '../l10n/app_localizations.dart';
import '../party_controller.dart';
import '../party_service.dart';
import '../widgets/common.dart';

class PartyTab extends StatelessWidget {
  const PartyTab({required this.controller, super.key});
  final AppController controller;

  // Listens to the party itself: the shell does not rebuild while a text field has the focus, which
  // is exactly the situation right after typing a code.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller.party,
    builder: (context, _) => controller.party.active
        ? _PartyView(controller: controller)
        : _PartyEntry(controller: controller),
  );
}

String? _errorText(AppLocalizations l, String? code) => switch (code) {
  null => null,
  'party_not_found' => l.partyErrorNotFound,
  'party_full' => l.partyErrorFull,
  'rate_limited' => l.partyErrorRateLimited,
  _ => l.partyErrorConnection,
};

class _PartyEntry extends StatefulWidget {
  const _PartyEntry({required this.controller});
  final AppController controller;
  @override
  State<_PartyEntry> createState() => _PartyEntryState();
}

class _PartyEntryState extends State<_PartyEntry> {
  final name = TextEditingController();
  final code = TextEditingController();

  PartyController get party => widget.controller.party;

  @override
  void initState() {
    super.initState();
    name.text = party.name;
  }

  @override
  void didUpdateWidget(_PartyEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The tab is built before the host has delivered the saved settings.
    if (name.text.isEmpty) name.text = party.name;
  }

  @override
  void dispose() {
    name.dispose();
    code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final error = _errorText(l, party.error);
    return Center(
      child: SingleChildScrollView(
        child: SizedBox(
          width: 380,
          child: AppCard(
            child: ListenableBuilder(
              listenable: Listenable.merge([name, code]),
              builder: (context, _) {
                final ready = !party.busy && name.text.trim().isNotEmpty;
                final canJoin = ready && code.text.length == partyCodeLength;
                void join() => party.join(name.text, code.text);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SectionTitle(l.party),
                    const SizedBox(height: 18),
                    TextField(
                      controller: name,
                      maxLength: 24,
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: l.partyName,
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: code,
                      inputFormatters: [_CodeFormatter()],
                      onSubmitted: canJoin ? (_) => join() : null,
                      style: context.numberStyle.copyWith(
                        fontSize: 20,
                        letterSpacing: 6,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        labelText: l.partyCode,
                      ),
                    ),
                    if (error != null) ...[
                      const SizedBox(height: 10),
                      Text(error, style: const TextStyle(color: tradingRed)),
                    ],
                    const SizedBox(height: 18),
                    FButton(
                      onPress: canJoin ? join : null,
                      child: Text(l.joinParty),
                    ),
                    const SizedBox(height: 10),
                    FButton(
                      onPress: ready ? () => party.create(name.text) : null,
                      variant: FButtonVariant.outline,
                      child: Text(l.createParty),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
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

class _PartyView extends StatefulWidget {
  const _PartyView({required this.controller});
  final AppController controller;
  @override
  State<_PartyView> createState() => _PartyViewState();
}

class _PartyViewState extends State<_PartyView> {
  bool showCosts = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final party = widget.controller.party;
    final rate = widget.controller.snapshot.divineRate;
    final error = _errorText(l, party.error);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                l.partyCode,
                style: TextStyle(color: context.colors.mutedForeground),
              ),
              const SizedBox(width: 12),
              SelectableText(
                party.code ?? '',
                style: context.numberStyle.copyWith(
                  fontSize: 24,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 4,
                  color: brandYellow,
                ),
              ),
              IconButton(
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: party.code ?? '')),
                icon: const AppSvg('copy', size: 16),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  error ?? '',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: tradingRed),
                ),
              ),
              FButton(
                onPress: party.busy ? null : party.leave,
                variant: FButtonVariant.outline,
                mainAxisSize: MainAxisSize.min,
                child: Text(l.leaveParty),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _metric(
                context,
                l.partyTotalRevenue,
                AmountView(
                  party.totalProfitEx,
                  rate,
                  fontSize: 22,
                  color: party.totalProfitEx < 0 ? tradingRed : tradingGreen,
                ),
              ),
              const SizedBox(width: 12),
              _metric(
                context,
                l.partyRevenuePerHour,
                AmountView(
                  party.perHourEx,
                  rate,
                  fontSize: 22,
                  color: party.perHourEx < 0 ? tradingRed : tradingGreen,
                ),
              ),
              const SizedBox(width: 12),
              _metric(context, l.mapCount, _number(party.mapCount)),
              const SizedBox(width: 12),
              _metric(
                context,
                l.totalKills,
                _number(party.kills.fold(0, (total, count) => total + count)),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 3, child: _members(context, l, party, rate)),
                const SizedBox(width: 20),
                Expanded(flex: 2, child: _loot(context, l, party, rate)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _number(int value) => Text(
    '$value',
    style: context.numberStyle.copyWith(
      fontSize: 22,
      fontWeight: FontWeight.w600,
    ),
  );

  Widget _metric(BuildContext context, String label, Widget value) => Expanded(
    child: AppCard(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.colors.mutedForeground),
          ),
          const SizedBox(height: 8),
          value,
        ],
      ),
    ),
  );

  Widget _members(
    BuildContext context,
    AppLocalizations l,
    PartyController party,
    double rate,
  ) => AppCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(18),
          child: SectionTitle(
            l.partyMembers,
            trailing: Text(
              '${party.members.length}',
              style: TextStyle(color: context.colors.mutedForeground),
            ),
          ),
        ),
        Divider(height: 1, color: context.colors.border),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: context.colors.mutedForeground,
            ),
            child: Row(
              children: [
                const Expanded(flex: 4, child: SizedBox()),
                Expanded(flex: 2, child: Text(l.profit)),
                Expanded(flex: 2, child: Text(l.revenuePerHour)),
                Expanded(flex: 2, child: Text(l.mapCount)),
                Expanded(flex: 2, child: Text(l.totalKills)),
              ],
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              for (final member in party.members)
                _member(context, l, party, member, rate),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _member(
    BuildContext context,
    AppLocalizations l,
    PartyController party,
    PartyMember member,
    double rate,
  ) {
    final selected = party.selectedMemberId == member.id;
    final muted = TextStyle(
      fontSize: 11,
      color: context.colors.mutedForeground,
    );
    final location = !member.online || !member.gameConnected
        ? l.partyOffline
        : member.inMap
        ? member.mapName
        : l.safeZone;
    return InkWell(
      onTap: () => party.selectMember(selected ? null : member.id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? brandYellow.withValues(alpha: .10) : null,
          border: Border(top: BorderSide(color: context.colors.border)),
        ),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: member.online && member.gameConnected
                          ? tradingGreen
                          : context.colors.mutedForeground,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          member.id == party.self
                              ? '${member.name} (${l.partyYou})'
                              : member.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          location,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: muted,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: AmountView(
                member.totalProfitEx,
                rate,
                fontSize: 12,
                color: member.totalProfitEx < 0 ? tradingRed : tradingGreen,
              ),
            ),
            Expanded(
              flex: 2,
              child: AmountView(member.perHourEx, rate, fontSize: 12),
            ),
            Expanded(
              flex: 2,
              child: Text(
                '${member.mapCount}',
                style: context.numberStyle.copyWith(fontSize: 12),
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                '${member.kills.fold(0, (total, count) => total + count)}',
                style: context.numberStyle.copyWith(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loot(
    BuildContext context,
    AppLocalizations l,
    PartyController party,
    double rate,
  ) {
    final pickups = [
      for (final entry in party.loot)
        if (entry.count > 0) entry,
    ];
    final costs = [
      for (final entry in party.loot)
        if (entry.count < 0) entry,
    ];
    final member = party.members
        .where((member) => member.id == party.selectedMemberId)
        .firstOrNull;
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(18),
            child: SectionTitle(member?.name ?? l.partyLoot),
          ),
          Divider(height: 1, color: context.colors.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
            child: LootTabs(
              pickups: pickups.length,
              costs: costs.length,
              showCosts: showCosts,
              onSelect: (value) => setState(() => showCosts = value),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: LootList(
                rows: showCosts ? costs : pickups,
                divineRate: rate,
                empty: showCosts ? l.noCosts : l.waitingForPickups,
                onPrice: (entry) => showManualPriceDialog(
                  context,
                  itemKey: entry.key,
                  name: entry.name,
                  divineRate: rate,
                  onApply: (value) =>
                      widget.controller.setManualPrice(entry.key, value),
                  onClear: () => widget.controller.clearManualPrice(entry.key),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
