import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../models/child.dart';
import '../models/driver.dart';
import '../models/payment.dart';
import '../models/service_record.dart';

const _uuid = Uuid();

class DatabaseService {
  DatabaseService._internal();
  static final DatabaseService instance = DatabaseService._internal();

  static const int schemaVersion = 6;

  Database? _db;

  Future<Database> get database async {
    _db ??= await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'pagobus.db');
    return openDatabase(
      path,
      version: schemaVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE drivers (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            company TEXT,
            phone TEXT,
            defaultAmount REAL NOT NULL,
            defaultFrequency TEXT NOT NULL,
            serviceWeekdays TEXT,
            standardDaysPerMonth INTEGER,
            assignedChildIds TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE children (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE payments (
            id TEXT PRIMARY KEY,
            driverId TEXT NOT NULL,
            date TEXT NOT NULL,
            amount REAL NOT NULL,
            paid INTEGER NOT NULL,
            isExtra INTEGER NOT NULL,
            note TEXT,
            childId TEXT,
            FOREIGN KEY (driverId) REFERENCES drivers (id) ON DELETE CASCADE,
            FOREIGN KEY (childId) REFERENCES children (id) ON DELETE SET NULL
          )
        ''');
        await db.execute('CREATE INDEX idx_payments_date ON payments (date)');
        await db.execute(
          'CREATE INDEX idx_payments_driver ON payments (driverId)',
        );
        await db.execute('''
          CREATE TABLE service_records (
            id TEXT PRIMARY KEY,
            driverId TEXT NOT NULL,
            date TEXT NOT NULL,
            received INTEGER NOT NULL,
            reason TEXT,
            FOREIGN KEY (driverId) REFERENCES drivers (id) ON DELETE CASCADE
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_service_records_driver_date ON service_records (driverId, date)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS children (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL
            )
          ''');
          await db.execute('ALTER TABLE payments ADD COLUMN childId TEXT');
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE drivers ADD COLUMN serviceWeekdays TEXT',
          );
          await db.execute('''
            CREATE TABLE IF NOT EXISTS service_records (
              id TEXT PRIMARY KEY,
              driverId TEXT NOT NULL,
              date TEXT NOT NULL,
              received INTEGER NOT NULL,
              reason TEXT,
              FOREIGN KEY (driverId) REFERENCES drivers (id) ON DELETE CASCADE
            )
          ''');
          await db.execute(
            'CREATE INDEX IF NOT EXISTS idx_service_records_driver_date ON service_records (driverId, date)',
          );
        }
        if (oldVersion < 4) {
          await db.execute(
            'ALTER TABLE drivers ADD COLUMN standardDaysPerMonth INTEGER',
          );
        }
        if (oldVersion < 5) {
          await db.execute(
            'ALTER TABLE drivers ADD COLUMN assignedChildIds TEXT',
          );
        }
        if (oldVersion < 6) {
          // Earlier versions auto-generated "received" attendance for the
          // whole month, including days that hadn't happened yet. Remove
          // those stray future entries; untouched ones (no reason) are the
          // only ones we can be sure were auto-generated rather than a
          // deliberate user edit.
          await db.execute(
            'DELETE FROM service_records WHERE date > ? AND received = 1 AND reason IS NULL',
            [ServiceRecord.dateKey(DateTime.now())],
          );
        }
      },
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
  }

  // --- Drivers ---

  Future<List<Driver>> getDrivers() async {
    final db = await database;
    final rows = await db.query('drivers', orderBy: 'name COLLATE NOCASE');
    return rows.map(Driver.fromMap).toList();
  }

  Future<void> upsertDriver(Driver driver) =>
      _updateOrInsert('drivers', driver.id, driver.toMap());

  /// INSERT OR REPLACE deletes the old row first, which would cascade to every
  /// payment and attendance entry of a driver being edited.
  Future<void> _updateOrInsert(
    String table,
    String id,
    Map<String, Object?> values,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      final updated = await txn.update(
        table,
        values,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (updated == 0) await txn.insert(table, values);
    });
  }

  Future<void> deleteDriver(String driverId) async {
    final db = await database;
    await db.delete('payments', where: 'driverId = ?', whereArgs: [driverId]);
    await db.delete(
      'service_records',
      where: 'driverId = ?',
      whereArgs: [driverId],
    );
    await db.delete('drivers', where: 'id = ?', whereArgs: [driverId]);
  }

  // --- Children ---

  Future<List<Child>> getChildren() async {
    final db = await database;
    final rows = await db.query('children', orderBy: 'name COLLATE NOCASE');
    return rows.map(Child.fromMap).toList();
  }

  Future<void> upsertChild(Child child) =>
      _updateOrInsert('children', child.id, child.toMap());

  Future<void> deleteChild(String childId) async {
    final db = await database;
    await db.transaction((txn) async {
      // Databases upgraded from v1 have no foreign key on childId.
      await txn.update(
        'payments',
        {'childId': null},
        where: 'childId = ?',
        whereArgs: [childId],
      );
      for (final row in await txn.query('drivers')) {
        final driver = Driver.fromMap(row);
        if (!driver.assignedChildIds.contains(childId)) continue;
        final remaining = {...driver.assignedChildIds}..remove(childId);
        await txn.update(
          'drivers',
          {'assignedChildIds': remaining.join(',')},
          where: 'id = ?',
          whereArgs: [driver.id],
        );
      }
      await txn.delete('children', where: 'id = ?', whereArgs: [childId]);
    });
  }

  // --- Payments ---

  Future<List<Payment>> getPaymentsForDriver(String driverId) async {
    final db = await database;
    final rows = await db.query(
      'payments',
      where: 'driverId = ?',
      whereArgs: [driverId],
      orderBy: 'date DESC',
    );
    return rows.map(Payment.fromMap).toList();
  }

  Future<List<Payment>> getPaymentsForChild(String childId) async {
    final db = await database;
    final rows = await db.query(
      'payments',
      where: 'childId = ?',
      whereArgs: [childId],
      orderBy: 'date DESC',
    );
    return rows.map(Payment.fromMap).toList();
  }

  Future<List<Payment>> getPaymentsForDate(DateTime date) async {
    final db = await database;
    final rows = await db.query(
      'payments',
      where: 'date = ?',
      whereArgs: [Payment.dateKey(date)],
    );
    return rows.map(Payment.fromMap).toList();
  }

  Future<List<Payment>> getPaymentsInRange(DateTime start, DateTime end) async {
    final db = await database;
    final rows = await db.query(
      'payments',
      where: 'date BETWEEN ? AND ?',
      whereArgs: [Payment.dateKey(start), Payment.dateKey(end)],
    );
    return rows.map(Payment.fromMap).toList();
  }

  Future<List<Payment>> getAllPayments() async {
    final db = await database;
    final rows = await db.query('payments', orderBy: 'date DESC');
    return rows.map(Payment.fromMap).toList();
  }

  Future<void> upsertPayment(Payment payment) async {
    final db = await database;
    await db.insert(
      'payments',
      payment.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deletePayment(String paymentId) async {
    final db = await database;
    await db.delete('payments', where: 'id = ?', whereArgs: [paymentId]);
  }

  // --- Service records (attendance) ---

  Future<List<ServiceRecord>> getServiceRecordsForDriver(
    String driverId,
  ) async {
    final db = await database;
    final rows = await db.query(
      'service_records',
      where: 'driverId = ?',
      whereArgs: [driverId],
      orderBy: 'date DESC',
    );
    return rows.map(ServiceRecord.fromMap).toList();
  }

  Future<List<ServiceRecord>> getServiceRecordsInRange(
    String driverId,
    DateTime start,
    DateTime end,
  ) async {
    final db = await database;
    final rows = await db.query(
      'service_records',
      where: 'driverId = ? AND date BETWEEN ? AND ?',
      whereArgs: [
        driverId,
        ServiceRecord.dateKey(start),
        ServiceRecord.dateKey(end),
      ],
      orderBy: 'date ASC',
    );
    return rows.map(ServiceRecord.fromMap).toList();
  }

  Future<List<ServiceRecord>> getAllServiceRecords() async {
    final db = await database;
    final rows = await db.query('service_records', orderBy: 'date DESC');
    return rows.map(ServiceRecord.fromMap).toList();
  }

  Future<void> upsertServiceRecord(ServiceRecord record) async {
    final db = await database;
    await db.insert(
      'service_records',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteServiceRecord(String id) async {
    final db = await database;
    await db.delete('service_records', where: 'id = ?', whereArgs: [id]);
  }

  /// Creates or updates the single attendance entry for [driverId] on
  /// [date], keeping it 1:1 with that day so calendar actions (adding a
  /// payment, marking a day serviceless) directly drive what Asistencia
  /// shows instead of it being auto-filled independently.
  Future<void> setServiceRecordForDriverDate(
    String driverId,
    DateTime date, {
    required bool received,
    String? reason,
  }) async {
    final db = await database;
    final existing = await db.query(
      'service_records',
      where: 'driverId = ? AND date = ?',
      whereArgs: [driverId, ServiceRecord.dateKey(date)],
    );
    await upsertServiceRecord(
      ServiceRecord(
        id: existing.isNotEmpty ? existing.first['id'] as String : _uuid.v4(),
        driverId: driverId,
        date: date,
        received: received,
        reason: received ? null : reason,
      ),
    );
  }

  Future<void> deleteServiceRecordForDriverDate(
    String driverId,
    DateTime date,
  ) async {
    final db = await database;
    await db.delete(
      'service_records',
      where: 'driverId = ? AND date = ?',
      whereArgs: [driverId, ServiceRecord.dateKey(date)],
    );
  }

  /// Wipes all app data and replaces it with the given data. Used by data
  /// import/restore.
  Future<void> replaceAllData({
    required List<Driver> drivers,
    required List<Child> children,
    required List<Payment> payments,
    List<ServiceRecord> serviceRecords = const [],
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('payments');
      await txn.delete('service_records');
      await txn.delete('children');
      await txn.delete('drivers');
      for (final driver in drivers) {
        await txn.insert('drivers', driver.toMap());
      }
      for (final child in children) {
        await txn.insert('children', child.toMap());
      }
      for (final payment in payments) {
        await txn.insert('payments', payment.toMap());
      }
      for (final record in serviceRecords) {
        await txn.insert('service_records', record.toMap());
      }
    });
  }
}
