import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flowtv/data/datasources/local/database_service.dart';
import 'package:flowtv/data/datasources/local/drift/app_database.dart';
import 'package:flutter_test/flutter_test.dart';

/// An empty in-memory database with the current schema, installed as the one
/// the app uses and closed after the test.
AppDatabase useTestDatabase() {
  final db = AppDatabase.fromConnection(DatabaseConnection(
    NativeDatabase.memory(
      setup: (raw) => raw.execute('PRAGMA foreign_keys = ON'),
    ),
    closeStreamsSynchronously: true,
  ));
  DatabaseService.instance = db;
  addTearDown(db.close);
  return db;
}
