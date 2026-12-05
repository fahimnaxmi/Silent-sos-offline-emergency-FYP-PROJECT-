import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DatabaseHelper {
  static final DatabaseHelper _instance = DatabaseHelper._internal();
  factory DatabaseHelper() => _instance;
  DatabaseHelper._internal();

  static Database? _db;

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await initDb();
    return _db!;
  }

  Future<Database> initDb() async {
    String path = join(await getDatabasesPath(), 'silentsos_whatsapp_v2.db');
    return await openDatabase(
      path,
      version: 1,
      onCreate: _onCreate,
    );
  }

  void _onCreate(Database db, int version) async {
    await db.execute(
      'CREATE TABLE contacts(id INTEGER PRIMARY KEY, name TEXT, phone TEXT, trigger_count INTEGER)',
    );
    await db.execute(
      'CREATE TABLE locations('
          'id INTEGER PRIMARY KEY AUTOINCREMENT, '
          'lat REAL, '
          'lng REAL, '
          'timestamp TEXT, '
          'contact_name TEXT, '
          'trigger_type TEXT'
          ')',
    );
  }

  // ==========================================
  // CONTACTS
  // ==========================================
  Future<void> insertContact(int id, String name, String phone, [int triggerCount = 0]) async {
    final dbClient = await db;
    await dbClient.insert(
      'contacts',
      {'id': id, 'name': name, 'phone': phone, 'trigger_count': triggerCount},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getContacts() async {
    final dbClient = await db;
    return await dbClient.query('contacts');
  }

  // ==========================================
  // GPS VAULT — dengan nama kenalan + jenis trigger
  // ==========================================
  Future<void> insertLocationWithContact(
      double lat,
      double lng,
      String timestamp,
      String contactName,
      String triggerType,
      ) async {
    final dbClient = await db;
    await dbClient.insert('locations', {
      'lat': lat,
      'lng': lng,
      'timestamp': timestamp,
      'contact_name': contactName,
      'trigger_type': triggerType,
    });
  }

  // ==========================================
  // BACKWARD COMPATIBILITY
  // ==========================================
  Future<void> insertLocation(double lat, double lng, String timestamp) async {
    final dbClient = await db;
    await dbClient.insert('locations', {
      'lat': lat,
      'lng': lng,
      'timestamp': timestamp,
      'contact_name': 'Unknown',
      'trigger_type': 'NORMAL',
    });
  }

  Future<List<Map<String, dynamic>>> getLocations() async {
    final dbClient = await db;
    return await dbClient.query('locations', orderBy: 'id DESC');
  }

  Future<void> deleteLocation(int id) async {
    final dbClient = await db;
    await dbClient.delete('locations', where: 'id = ?', whereArgs: [id]);
  }
}
