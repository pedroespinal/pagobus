import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

import '../l10n/app_localizations.dart';
import '../models/child.dart';
import '../models/driver.dart';
import '../models/payment.dart';
import '../models/service_record.dart';
import '../services/database_service.dart';
import '../services/day_actions_service.dart';
import '../services/holiday_service.dart';
import '../services/settings_service.dart';
import '../utils/currency_formatter.dart';
import 'add_payment_sheet.dart';
import 'bulk_days_sheet.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _focusedDay = DateTime.now();
  DateTime _selectedDay = DateTime.now();
  Map<String, List<Payment>> _paymentsByDay = {};
  Map<String, List<ServiceRecord>> _noServiceByDay = {};
  List<Driver> _drivers = [];
  List<Child> _children = [];
  bool _selectedDayExcluded = false;

  /// Multi-day selection: tapping a day adds or removes it.
  bool _selecting = false;
  final Map<String, DateTime> _picked = {};

  @override
  void initState() {
    super.initState();
    _loadDrivers();
    _loadChildren();
    _loadMonth(_focusedDay);
    _refreshExclusion(_selectedDay);
  }

  Future<void> _loadDrivers() async {
    final drivers = await DatabaseService.instance.getDrivers();
    if (mounted) setState(() => _drivers = drivers);
  }

  Future<void> _loadChildren() async {
    final children = await DatabaseService.instance.getChildren();
    if (mounted) setState(() => _children = children);
  }

  Future<void> _loadMonth(DateTime month) async {
    final start = DateTime(month.year, month.month - 1, 1);
    final end = DateTime(month.year, month.month + 2, 0);
    final payments = await DatabaseService.instance.getPaymentsInRange(
      start,
      end,
    );
    final noService = await DayActionsService.noServiceByDay(start, end);
    final grouped = <String, List<Payment>>{};
    for (final p in payments) {
      grouped.putIfAbsent(Payment.dateKey(p.date), () => []).add(p);
    }
    if (mounted) {
      setState(() {
        _paymentsByDay = grouped;
        _noServiceByDay = noService;
      });
    }
  }

  Future<void> _refreshExclusion(DateTime day) async {
    final excluded = await HolidayService.instance.isExcludedDay(day);
    if (mounted) setState(() => _selectedDayExcluded = excluded);
  }

  List<Payment> _eventsForDay(DateTime day) {
    return _paymentsByDay[Payment.dateKey(day)] ?? [];
  }

  void _toggleDay(DateTime day) {
    final key = Payment.dateKey(day);
    if (_picked.remove(key) == null) {
      _picked[key] = DateTime(day.year, day.month, day.day);
    }
  }

  void _startSelecting([DateTime? day]) {
    setState(() {
      _selecting = true;
      if (day != null) {
        _focusedDay = day;
        _picked[Payment.dateKey(day)] = DateTime(day.year, day.month, day.day);
      }
    });
  }

  void _stopSelecting() {
    setState(() {
      _selecting = false;
      _picked.clear();
    });
  }

  /// Adds every day of the visible month on which some driver works, skipping
  /// holidays and, in the current month, days that haven't happened yet.
  Future<void> _selectServiceDays() async {
    final month = _focusedDay;
    final now = DateTime.now();
    final weekdays = _drivers.expand((d) => d.serviceWeekdays).toSet();
    final isCurrentMonth = month.year == now.year && month.month == now.month;
    final last = isCurrentMonth
        ? now.day
        : DateTime(month.year, month.month + 1, 0).day;
    final days = <DateTime>[];
    for (var d = 1; d <= last; d++) {
      final date = DateTime(month.year, month.month, d);
      if (!weekdays.contains(date.weekday)) continue;
      if (await HolidayService.instance.isHoliday(date)) continue;
      days.add(date);
    }
    if (!mounted || !_selecting) return;
    setState(() {
      for (final day in days) {
        _picked[Payment.dateKey(day)] = day;
      }
    });
  }

  Future<void> _openBulkSheet() async {
    final days = _picked.values.toList()..sort();
    final message = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) =>
          BulkDaysSheet(days: days, drivers: _drivers, children: _children),
    );
    if (!mounted) return;
    // Reload even when dismissed: the action may have finished meanwhile.
    await _loadMonth(_focusedDay);
    if (message == null || !mounted) return;
    _stopSelecting();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openAddPayment({Payment? existing}) async {
    if (_drivers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(AppLocalizations.of(context)!.noDrivers)),
      );
      return;
    }
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => AddPaymentSheet(
        date: DateTime(
          _selectedDay.year,
          _selectedDay.month,
          _selectedDay.day,
        ),
        isExcludedDay: _selectedDayExcluded,
        drivers: _drivers,
        children: _children,
        existing: existing,
      ),
    );
    if (saved == true) {
      _loadMonth(_focusedDay);
    }
  }

  Future<void> _togglePaid(Payment payment) async {
    await DatabaseService.instance.upsertPayment(
      payment.copyWith(paid: !payment.paid),
    );
    _loadMonth(_focusedDay);
  }

  Future<void> _deletePayment(Payment payment) async {
    final l10n = AppLocalizations.of(context)!;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.confirmDeleteTitle),
        content: Text(l10n.confirmDeletePayment),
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
    if (confirm == true) {
      await DayActionsService.deletePayment(payment);
      _loadMonth(_focusedDay);
    }
  }

  Future<void> _removeNoService(ServiceRecord record) async {
    await DatabaseService.instance.deleteServiceRecord(record.id);
    _loadMonth(_focusedDay);
  }

  Future<void> _markNoService() async {
    if (_drivers.isEmpty) return;
    final l10n = AppLocalizations.of(context)!;
    var selectedDriver = _drivers.first;
    final reasonController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(l10n.markNoServiceTitle),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_drivers.length > 1) ...[
                  DropdownButtonFormField<Driver>(
                    initialValue: selectedDriver,
                    decoration: InputDecoration(labelText: l10n.driverLabel),
                    items: _drivers
                        .map(
                          (d) =>
                              DropdownMenuItem(value: d, child: Text(d.name)),
                        )
                        .toList(),
                    onChanged: (d) => setDialogState(
                      () => selectedDriver = d ?? selectedDriver,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  controller: reasonController,
                  autofocus: _drivers.length <= 1,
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
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.of(context).pop(true);
                }
              },
              child: Text(l10n.save),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true) {
      await DayActionsService.markNoService(selectedDriver.id, [
        _selectedDay,
      ], reasonController.text.trim());
      await _loadMonth(_focusedDay);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(l10n.noServiceSaved)));
      }
    }
  }

  String _driverName(String driverId) {
    final match = _drivers.where((d) => d.id == driverId);
    return match.isEmpty ? '' : match.first.name;
  }

  String? _childName(String? childId) {
    if (childId == null) return null;
    final match = _children.where((c) => c.id == childId);
    return match.isEmpty ? null : match.first.name;
  }

  /// One dot per payment (green paid, orange pending) and a red cross on days
  /// without service.
  Widget? _buildMarkers(
    BuildContext context,
    DateTime day,
    List<Payment> payments,
  ) {
    final noService = _noServiceByDay.containsKey(Payment.dateKey(day));
    if (payments.isEmpty && !noService) return null;
    return Positioned(
      bottom: 1,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final payment in payments.take(3))
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.symmetric(horizontal: 0.5),
              decoration: BoxDecoration(
                color: payment.paid ? Colors.green : Colors.orange,
                shape: BoxShape.circle,
              ),
            ),
          if (noService)
            const Icon(Icons.close, size: 10, color: Colors.red),
        ],
      ),
    );
  }

  List<Widget> _dayDetails(AppLocalizations l10n) {
    final currencyCode = SettingsService.instance.currencyCode;
    final events = _eventsForDay(_selectedDay);
    final noService = _noServiceByDay[Payment.dateKey(_selectedDay)] ?? [];
    if (events.isEmpty && noService.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(32),
          child: Center(child: Text(l10n.noPaymentsForDay)),
        ),
      ];
    }
    return [
      for (final record in noService)
        ListTile(
          leading: const Icon(Icons.cancel, color: Colors.red),
          title: Text(
            '${_driverName(record.driverId)} · ${l10n.notReceived}',
          ),
          subtitle: Text(record.reason ?? ''),
          trailing: IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () => _removeNoService(record),
          ),
        ),
      for (final payment in events)
        ListTile(
          leading: Icon(
            payment.paid ? Icons.check_circle : Icons.pending,
            color: payment.paid ? Colors.green : Colors.orange,
          ),
          title: Text(
            _childName(payment.childId) != null
                ? '${_driverName(payment.driverId)} · ${_childName(payment.childId)}'
                : _driverName(payment.driverId),
          ),
          subtitle: Text(
            formatAmount(payment.amount, currencyCode) +
                (payment.isExtra ? ' · ${l10n.extraServiceLabel}' : ''),
          ),
          onTap: () => _openAddPayment(existing: payment),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(payment.paid ? Icons.undo : Icons.check),
                tooltip: payment.paid ? l10n.markAsUnpaid : l10n.markAsPaid,
                onPressed: () => _togglePaid(payment),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _deletePayment(payment),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _selectionDetails(AppLocalizations l10n, String locale) {
    final currencyCode = SettingsService.instance.currencyCode;
    final format = DateFormat.MMMEd(locale);
    final days = _picked.values.toList()..sort();
    return [
      for (final day in days)
        ListTile(
          dense: true,
          title: Text(format.format(day)),
          subtitle:
              _eventsForDay(day).isEmpty &&
                  !_noServiceByDay.containsKey(Payment.dateKey(day))
              ? null
              : Text(
            [
              if (_noServiceByDay.containsKey(Payment.dateKey(day)))
                l10n.notReceived,
              for (final p in _eventsForDay(day))
                '${_driverName(p.driverId)} ${formatAmount(p.amount, currencyCode)} '
                    '(${p.paid ? l10n.paid : l10n.unpaid})',
            ].join(' · '),
          ),
          trailing: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => setState(() => _toggleDay(day)),
          ),
        ),
    ];
  }

  PreferredSizeWidget _appBar(AppLocalizations l10n) {
    if (_selecting) {
      return AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.cancel,
          onPressed: _stopSelecting,
        ),
        title: Text(
          l10n.selectedDaysCount(_picked.length),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.done_all),
            tooltip: l10n.selectServiceDaysTooltip,
            onPressed: _selectServiceDays,
          ),
        ],
      );
    }
    return AppBar(
      title: Text(l10n.calendarTitle),
      actions: [
        IconButton(
          icon: const Icon(Icons.library_add_check_outlined),
          tooltip: l10n.selectDaysTooltip,
          onPressed: _drivers.isEmpty ? null : _startSelecting,
        ),
        IconButton(
          icon: const Icon(Icons.event_busy_outlined),
          tooltip: l10n.markNoServiceTooltip,
          onPressed: _drivers.isEmpty ? null : _markNoService,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final scheme = Theme.of(context).colorScheme;
    final locale = Localizations.localeOf(context).languageCode;

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopSelecting();
      },
      child: Scaffold(
        appBar: _appBar(l10n),
        // One scrollable list, so short or landscape screens don't overflow.
        body: ListView(
          padding: EdgeInsets.only(
            bottom: 96 + MediaQuery.of(context).padding.bottom,
          ),
          children: [
            TableCalendar<Payment>(
              locale: locale,
              firstDay: DateTime.utc(2020, 1, 1),
              lastDay: DateTime.utc(2035, 12, 31),
              focusedDay: _focusedDay,
              availableGestures: AvailableGestures.horizontalSwipe,
              selectedDayPredicate: (day) => _selecting
                  ? _picked.containsKey(Payment.dateKey(day))
                  : isSameDay(day, _selectedDay),
              eventLoader: _eventsForDay,
              onDaySelected: (selected, focused) {
                setState(() {
                  _focusedDay = focused;
                  if (_selecting) {
                    _toggleDay(selected);
                  } else {
                    _selectedDay = selected;
                  }
                });
                if (!_selecting) _refreshExclusion(selected);
              },
              onDayLongPressed: (day, focused) {
                if (_drivers.isNotEmpty) _startSelecting(day);
              },
              onPageChanged: (focused) {
                setState(() => _focusedDay = focused);
                _loadMonth(focused);
              },
              calendarBuilders: CalendarBuilders(markerBuilder: _buildMarkers),
              calendarStyle: CalendarStyle(
                todayDecoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.4),
                  shape: BoxShape.circle,
                ),
                todayTextStyle: TextStyle(color: scheme.onSurface),
                selectedDecoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                ),
                selectedTextStyle: TextStyle(color: scheme.onPrimary),
                weekendTextStyle: TextStyle(color: scheme.outline),
              ),
              headerStyle: const HeaderStyle(formatButtonVisible: false),
            ),
            const Divider(height: 1),
            if (!_selecting && _selectedDayExcluded)
              Container(
                width: double.infinity,
                color: scheme.surfaceContainerHighest,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Text(
                  '${_isWeekend(_selectedDay) ? l10n.weekendLabel : l10n.holidayLabel} · ${l10n.extraServiceHint}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (_selecting)
              ..._selectionDetails(l10n, locale)
            else
              ..._dayDetails(l10n),
          ],
        ),
        floatingActionButton: _selecting
            ? (_picked.isEmpty
                  ? null
                  : FloatingActionButton.extended(
                      onPressed: _openBulkSheet,
                      icon: const Icon(Icons.playlist_add_check),
                      label: Text('${l10n.assignButton} (${_picked.length})'),
                    ))
            : FloatingActionButton.extended(
                onPressed: () => _openAddPayment(),
                icon: const Icon(Icons.add),
                label: Text(
                  _selectedDayExcluded
                      ? l10n.addExtraService
                      : l10n.addPayment,
                ),
              ),
      ),
    );
  }

  bool _isWeekend(DateTime day) =>
      day.weekday == DateTime.saturday || day.weekday == DateTime.sunday;
}
