import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/attendance_record.dart';

class DatabaseService {
  static final DatabaseService instance = DatabaseService._init();
  static Database? _database;

  DatabaseService._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('gps_attendance.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 4,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
    );
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE attendance (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        type TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        dateLabel TEXT NOT NULL,
        timeLabel TEXT NOT NULL,
        latitude REAL NOT NULL,
        longitude REAL NOT NULL,
        accuracy REAL NOT NULL,
        altitude REAL NOT NULL,
        heading REAL,
        address TEXT NOT NULL,
        imagePath TEXT NOT NULL,
        employeeId TEXT,
        employeeName TEXT,
        hasPermit INTEGER,
        lateMinutes INTEGER,
        earlyLeaveMinutes INTEGER,
        statusLabel TEXT,
        statusCode INTEGER,
        validity TEXT
      )
    ''');
  }

  Future _upgradeDB(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE attendance ADD COLUMN employeeId TEXT');
      await db.execute('ALTER TABLE attendance ADD COLUMN employeeName TEXT');
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE attendance ADD COLUMN hasPermit INTEGER');
      await db.execute('ALTER TABLE attendance ADD COLUMN lateMinutes INTEGER');
      await db.execute(
          'ALTER TABLE attendance ADD COLUMN earlyLeaveMinutes INTEGER');
      await db.execute('ALTER TABLE attendance ADD COLUMN statusLabel TEXT');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE attendance ADD COLUMN statusCode INTEGER');
      await db.execute('ALTER TABLE attendance ADD COLUMN validity TEXT');
    }
  }

  Future<int> insertRecord(AttendanceRecord record) async {
    final db = await instance.database;
    return await db.insert('attendance', record.toMap());
  }

  Future<List<AttendanceRecord>> getAllRecords() async {
    final db = await instance.database;
    final result = await db.query('attendance', orderBy: 'id DESC');
    return result.map((json) => AttendanceRecord.fromMap(json)).toList();
  }

  Future<AttendanceRecord?> getTodayRecordByType(
      String type, String dateLabel) async {
    final db = await instance.database;
    final result = await db.query(
      'attendance',
      where: 'type = ? AND dateLabel = ?',
      whereArgs: [type, dateLabel],
      orderBy: 'id DESC',
      limit: 1,
    );
    if (result.isNotEmpty) {
      return AttendanceRecord.fromMap(result.first);
    }
    return null;
  }
}
