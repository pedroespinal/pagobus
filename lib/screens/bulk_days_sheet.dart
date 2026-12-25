import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/child.dart';
import '../models/driver.dart';
import '../services/day_actions_service.dart';
import '../services/holiday_service.dart';
import '../services/recurring_payment_service.dart';
import '../utils/amount_parser.dart';

enum BulkAction { addPayment, markPaid, markUnpaid, noService, delete }

/// Bottom sheet that applies one action to every selected day. Pops with the
/// message to show once the action is done.
class BulkDaysSheet extends StatefulWidget {
  final List<DateTime> days;
  final List<Driver> drivers;
  final List<Child> children;

  const BulkDaysSheet({
    super.key,
    required this.days,
    required this.drivers,
    this.children = const [],
  });

  @override
  State<BulkDaysSheet> createState() => _BulkDaysSheetState();
}

class _BulkDaysSheetState extends State<BulkDaysSheet> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  final _reasonController = TextEditingController();
  BulkAction _action = BulkAction.addPayment;

  /// Null means "every driver", only offered for actions on existing payments.
  Driver? _driver;
  Child? _child;
  bool _paid = true;
  bool _saving = false;
  int _excludedDays = 0;

  @override
  void initState() {
    super.initState();
    _selectDriver(widget.drivers.first);
    _countExcludedDays();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    _reasonController.dispose();
    super.dispose();
  }

  Future<void> _countExcludedDays() async {
    var count = 0;
    for (final day in widget.days) {
      if (await HolidayService.instance.isExcludedDay(day)) count++;
    }
    if (mounted) setState(() => _excludedDays = count);
  }

  bool get _needsDriver =>
      _action == BulkAction.addPayment || _action == BulkAction.noService;

  List<Child> get _driverChildren {
    final ids = _driver?.assignedChildIds ?? const <String>{};
    if (ids.isEmpty) return widget.children;
    return widget.children.where((c) => ids.contains(c.id)).toList();
  }

  void _selectDriver(Driver? driver) {
    _driver = driver;
    if (driver == null) return;
    _amountController.text = RecurringPaymentService.dailyRate(
      driver,
      widget.days.first,
    ).toStringAsFixed(2);
    final options = _driverChildren;
    if (driver.assignedChildIds.length == 1 && options.length == 1) {
      _child = options.first;
    } else if (!options.any((c) => c.id == _child?.id)) {
      _child = null;
    }
  }

  Future<bool> _confirmDelete(int count) async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.confirmDeleteTitle),
        content: Text(l10n.bulkConfirmDelete(count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    return confirm ?? false;
  }

  Future<void> _apply() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() => _saving = true);
    var applied = false;
    try {
      final String message;
      switch (_action) {
        case BulkAction.addPayment:
          final note = _noteController.text.trim();
          final result = await DayActionsService.addPayments(
            driver: _driver!,
            days: widget.days,
            amount: parseAmount(_amountController.text)!,
            paid: _paid,
            childId: _child?.id,
            note: note.isEmpty ? null : note,
          );
          message = [
            l10n.bulkAdded(result.created),
            if (result.skippedPaid > 0)
              l10n.bulkSkippedPaid(result.skippedPaid),
            if (result.skippedNoService > 0)
              l10n.bulkSkippedNoService(result.skippedNoService),
          ].join(' ');
        case BulkAction.markPaid:
        case BulkAction.markUnpaid:
          final changed = await DayActionsService.setPaid(
            widget.days,
            paid: _action == BulkAction.markPaid,
            driverId: _driver?.id,
          );
          message = l10n.bulkUpdated(changed);
        case BulkAction.noService:
          await DayActionsService.markNoService(
            _driver!.id,
            widget.days,
            _reasonController.text.trim(),
          );
          message = l10n.bulkNoServiceSaved(widget.days.length);
        case BulkAction.delete:
          final payments = await DayActionsService.paymentsOn(
            widget.days,
            driverId: _driver?.id,
          );
          if (!mounted) return;
          if (payments.isEmpty) {
            message = l10n.bulkDeleted(0);
          } else {
            if (!await _confirmDelete(payments.length)) return;
            message = l10n.bulkDeleted(
              await DayActionsService.deletePayments(
                widget.days,
                driverId: _driver?.id,
              ),
            );
          }
      }
      applied = true;
      if (mounted) Navigator.of(context).pop(message);
    } finally {
      if (mounted && !applied) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final actions = {
      BulkAction.addPayment: l10n.addPayment,
      BulkAction.markPaid: l10n.markAsPaid,
      BulkAction.markUnpaid: l10n.markAsUnpaid,
      BulkAction.noService: l10n.markNoServiceTitle,
      BulkAction.delete: l10n.bulkDeletePayments,
    };
    final showDriver =
        widget.drivers.length > 1; // a single driver needs no picker

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom:
            MediaQuery.of(context).viewInsets.bottom +
            MediaQuery.of(context).padding.bottom +
            20,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.selectedDaysCount(widget.days.length),
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: actions.entries
                    .map(
                      (e) => ChoiceChip(
                        label: Text(e.value),
                        selected: _action == e.key,
                        onSelected: (_) => setState(() {
                          _action = e.key;
                          if (_needsDriver && _driver == null) {
                            _selectDriver(widget.drivers.first);
                          }
                        }),
                      ),
                    )
                    .toList(),
              ),
              if (showDriver) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<Driver?>(
                  key: ValueKey('driver-$_needsDriver-${_driver?.id}'),
                  initialValue: _driver,
                  decoration: InputDecoration(labelText: l10n.driverLabel),
                  items: [
                    if (!_needsDriver)
                      DropdownMenuItem<Driver?>(
                        value: null,
                        child: Text(l10n.allDrivers),
                      ),
                    ...widget.drivers.map(
                      (d) => DropdownMenuItem<Driver?>(
                        value: d,
                        child: Text(d.name),
                      ),
                    ),
                  ],
                  onChanged: (d) => setState(() => _selectDriver(d)),
                ),
              ],
              if (_action == BulkAction.addPayment) ...[
                if (widget.children.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<Child?>(
                    key: ValueKey('child-${_driver?.id}'),
                    initialValue: _child,
                    decoration: InputDecoration(labelText: l10n.childLabel),
                    items: [
                      DropdownMenuItem<Child?>(
                        value: null,
                        child: Text(l10n.noChildSelected),
                      ),
                      ..._driverChildren.map(
                        (c) => DropdownMenuItem<Child?>(
                          value: c,
                          child: Text(c.name),
                        ),
                      ),
                    ],
                    onChanged: (c) => _child = c,
                  ),
                ],
                const SizedBox(height: 12),
                TextFormField(
                  controller: _amountController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: l10n.amountPerDayLabel,
                  ),
                  validator: (v) {
                    final parsed = parseAmount(v ?? '');
                    return parsed == null || parsed <= 0
                        ? l10n.invalidAmount
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _noteController,
                  decoration: InputDecoration(labelText: l10n.noteLabel),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_paid ? l10n.paid : l10n.unpaid),
                  value: _paid,
                  onChanged: (v) => setState(() => _paid = v),
                ),
                if (_excludedDays > 0)
                  Text(
                    l10n.bulkExtraDaysHint(_excludedDays),
                    style: theme.textTheme.bodySmall,
                  ),
              ],
              if (_action == BulkAction.noService) ...[
                const SizedBox(height: 12),
                TextFormField(
                  controller: _reasonController,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: l10n.reasonLabel,
                    hintText: l10n.reasonHint,
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? l10n.reasonRequired
                      : null,
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _saving ? null : _apply,
                    child: Text(l10n.applyButton),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
