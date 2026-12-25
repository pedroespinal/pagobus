import 'package:uuid/uuid.dart';

import '../models/driver.dart';
import '../models/payment.dart';
import '../models/service_record.dart';
import 'database_service.dart';
import 'holiday_service.dart';

const _uuid = Uuid();

/// Outcome of registering payments on several days at once.
class BulkAddResult {
  final int created;
  final int skippedPaid;
  final int skippedNoService;

  const BulkAddResult({
    required this.created,
    required this.skippedPaid,
    required this.skippedNoService,
  });
}

/// The calendar actions that touch both payments and attendance, for one day
/// or for many selected days.
class DayActionsService {
  static DatabaseService get _db => DatabaseService.instance;

  /// Attendance is never recorded ahead of time: a payment made in advance
  /// does not mean the service already happened.
  static bool _hasHappened(DateTime date) =>
      Payment.dateKey(date).compareTo(Payment.dateKey(DateTime.now())) <= 0;

  /// Saves a single payment (new or edited) and keeps attendance consistent.
  static Future<void> savePayment(Payment payment, {Payment? previous}) async {
    await _db.upsertPayment(payment);
    if (previous != null && previous.driverId != payment.driverId) {
      await _dropImpliedAttendance(previous.driverId, previous.date);
    }
    if (!_hasHappened(payment.date)) return;
    final isEditOfSameDriver =
        previous != null && previous.driverId == payment.driverId;
    // Correcting an existing payment must not overwrite a "not received" mark.
    if (isEditOfSameDriver) return;
    await _db.setServiceRecordForDriverDate(
      payment.driverId,
      payment.date,
      received: true,
    );
  }

  static Future<void> deletePayment(Payment payment) async {
    await _db.deletePayment(payment.id);
    await _dropImpliedAttendance(payment.driverId, payment.date);
  }

  /// Removes the "received" entry a payment implied once no payment is left
  /// for that driver and day. "Not received" entries were typed by the user
  /// and are kept.
  static Future<void> _dropImpliedAttendance(
    String driverId,
    DateTime date,
  ) async {
    final sameDay = await _db.getPaymentsForDate(date);
    if (sameDay.any((p) => p.driverId == driverId)) return;
    final records = await _db.getServiceRecordsInRange(driverId, date, date);
    for (final record in records.where((r) => r.received)) {
      await _db.deleteServiceRecord(record.id);
    }
  }

  /// Registers one payment on each of [days]. Days that already have a
  /// payment for this driver and child, or are marked as not received, are
  /// left alone.
  static Future<BulkAddResult> addPayments({
    required Driver driver,
    required Iterable<DateTime> days,
    required double amount,
    required bool paid,
    String? childId,
    String? note,
  }) async {
    var created = 0;
    var skippedPaid = 0;
    var skippedNoService = 0;

    for (final day in days) {
      final date = DateTime(day.year, day.month, day.day);
      final records = await _db.getServiceRecordsInRange(driver.id, date, date);
      if (records.any((r) => !r.received)) {
        skippedNoService++;
        continue;
      }
      final sameDay = await _db.getPaymentsForDate(date);
      final alreadyThere = sameDay.any(
        (p) =>
            p.driverId == driver.id &&
            (childId == null || p.childId == null || p.childId == childId),
      );
      if (alreadyThere) {
        skippedPaid++;
        continue;
      }
      await savePayment(
        Payment(
          id: _uuid.v4(),
          driverId: driver.id,
          date: date,
          amount: amount,
          paid: paid,
          isExtra: await HolidayService.instance.isExcludedDay(date),
          childId: childId,
          note: note,
        ),
      );
      created++;
    }

    return BulkAddResult(
      created: created,
      skippedPaid: skippedPaid,
      skippedNoService: skippedNoService,
    );
  }

  /// The payments on [days], limited to [driverId] when given.
  static Future<List<Payment>> paymentsOn(
    Iterable<DateTime> days, {
    String? driverId,
  }) async {
    final result = <Payment>[];
    for (final day in days) {
      final sameDay = await _db.getPaymentsForDate(day);
      result.addAll(
        sameDay.where((p) => driverId == null || p.driverId == driverId),
      );
    }
    return result;
  }

  /// Returns how many payments changed state.
  static Future<int> setPaid(
    Iterable<DateTime> days, {
    required bool paid,
    String? driverId,
  }) async {
    var changed = 0;
    for (final payment in await paymentsOn(days, driverId: driverId)) {
      if (payment.paid == paid) continue;
      await _db.upsertPayment(payment.copyWith(paid: paid));
      changed++;
    }
    return changed;
  }

  /// Returns how many payments were deleted.
  static Future<int> deletePayments(
    Iterable<DateTime> days, {
    String? driverId,
  }) async {
    final payments = await paymentsOn(days, driverId: driverId);
    for (final payment in payments) {
      await deletePayment(payment);
    }
    return payments.length;
  }

  static Future<void> markNoService(
    String driverId,
    Iterable<DateTime> days,
    String reason,
  ) async {
    for (final day in days) {
      await _db.setServiceRecordForDriverDate(
        driverId,
        DateTime(day.year, day.month, day.day),
        received: false,
        reason: reason,
      );
    }
  }

  /// Days with a "not received" mark between [start] and [end], by date key.
  static Future<Map<String, List<ServiceRecord>>> noServiceByDay(
    DateTime start,
    DateTime end,
  ) async {
    final from = ServiceRecord.dateKey(start);
    final to = ServiceRecord.dateKey(end);
    final grouped = <String, List<ServiceRecord>>{};
    for (final record in await _db.getAllServiceRecords()) {
      final key = ServiceRecord.dateKey(record.date);
      if (record.received || key.compareTo(from) < 0 || key.compareTo(to) > 0) {
        continue;
      }
      grouped.putIfAbsent(key, () => []).add(record);
    }
    return grouped;
  }
}
