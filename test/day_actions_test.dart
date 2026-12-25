import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:pagobus/models/child.dart';
import 'package:pagobus/models/driver.dart';
import 'package:pagobus/models/payment.dart';
import 'package:pagobus/services/database_service.dart';
import 'package:pagobus/services/day_actions_service.dart';
import 'package:pagobus/services/recurring_payment_service.dart';
import 'package:pagobus/utils/amount_parser.dart';

const driver = Driver(
  id: 'd1',
  name: 'Juan',
  defaultAmount: 6000,
  defaultFrequency: PaymentFrequency.monthly,
);

void main() {
  final db = DatabaseService.instance;
  // Mon 2 Nov 2026 to Fri 13 Nov 2026: ten service days, all in the past.
  final tenDays = [
    for (final d in [2, 3, 4, 5, 6, 9, 10, 11, 12, 13]) DateTime(2026, 11, d),
  ];

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final dir = await Directory.systemTemp.createTemp('pagobus_test');
    await databaseFactory.setDatabasesPath(dir.path);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await db.replaceAllData(drivers: [], children: [], payments: []);
    await db.upsertDriver(driver);
  });

  Future<BulkAddResult> addTen() => DayActionsService.addPayments(
    driver: driver,
    days: tenDays,
    amount: 300,
    paid: false,
  );

  test('editing a driver keeps their payments and attendance', () async {
    await addTen();
    await db.upsertDriver(driver.copyWith(name: 'Juan P.'));

    expect(await db.getPaymentsForDriver('d1'), hasLength(10));
    expect(await db.getServiceRecordsForDriver('d1'), hasLength(10));
    expect((await db.getDrivers()).single.name, 'Juan P.');
  });

  test('adds one payment per selected day and never twice', () async {
    expect((await addTen()).created, 10);
    final again = await addTen();

    expect(again.created, 0);
    expect(again.skippedPaid, 10);
    expect(await db.getPaymentsForDriver('d1'), hasLength(10));
  });

  test('leaves days marked as no service alone', () async {
    await DayActionsService.markNoService('d1', tenDays.take(2), 'Bus roto');
    final result = await addTen();

    expect(result.created, 8);
    expect(result.skippedNoService, 2);
    final records = await db.getServiceRecordsForDriver('d1');
    expect(records.where((r) => !r.received), hasLength(2));
  });

  test('does not record attendance for future days', () async {
    final future = DateTime.now().add(const Duration(days: 30));
    await DayActionsService.addPayments(
      driver: driver,
      days: [future],
      amount: 300,
      paid: true,
    );

    expect(await db.getPaymentsForDriver('d1'), hasLength(1));
    expect(await db.getServiceRecordsForDriver('d1'), isEmpty);
  });

  test('marks paid and deletes across the selection', () async {
    await addTen();

    expect(await DayActionsService.setPaid(tenDays, paid: true), 10);
    expect(await DayActionsService.setPaid(tenDays, paid: true), 0);
    expect(await DayActionsService.deletePayments(tenDays.take(4)), 4);
    expect(await db.getPaymentsForDriver('d1'), hasLength(6));
    expect(await db.getServiceRecordsForDriver('d1'), hasLength(6));
  });

  test('editing a payment keeps a not-received mark', () async {
    await addTen();
    await DayActionsService.markNoService('d1', [tenDays.first], 'Enfermo');
    final payment = (await db.getPaymentsForDate(tenDays.first)).single;

    await DayActionsService.savePayment(
      payment.copyWith(amount: 350),
      previous: payment,
    );

    final records = await db.getServiceRecordsInRange(
      'd1',
      tenDays.first,
      tenDays.first,
    );
    expect(records.single.received, isFalse);
  });

  test('deleting a child clears it from payments and drivers', () async {
    await db.upsertChild(const Child(id: 'c1', name: 'Ana'));
    await db.upsertDriver(driver.copyWith(assignedChildIds: {'c1'}));
    await db.upsertPayment(
      Payment(
        id: 'p1',
        driverId: 'd1',
        date: tenDays.first,
        amount: 300,
        paid: true,
        childId: 'c1',
      ),
    );

    await db.deleteChild('c1');

    expect((await db.getPaymentsForDriver('d1')).single.childId, isNull);
    expect((await db.getDrivers()).single.assignedChildIds, isEmpty);
  });

  test('a holiday on billing day still bills that week', () async {
    // 25 Dec 2026 and 1 Jan 2027 are Fridays and holidays.
    const weekly = Driver(
      id: 'w',
      name: 'Semanal',
      defaultAmount: 1500,
      defaultFrequency: PaymentFrequency.weekly,
    );
    await db.upsertDriver(weekly);

    await RecurringPaymentService.generateForMonth(weekly, DateTime(2026, 12));

    final days = (await db.getPaymentsForDriver('w'))
        .map((p) => p.date.day)
        .toList()
      ..sort();
    expect(days, [4, 11, 18, 24]);
  });

  test('parses amounts with either separator', () {
    expect(parseAmount('1,500'), 1500);
    expect(parseAmount('1,500.50'), 1500.5);
    expect(parseAmount('1.500,50'), 1500.5);
    expect(parseAmount('300,5'), 300.5);
    expect(parseAmount('abc'), isNull);
  });
}
