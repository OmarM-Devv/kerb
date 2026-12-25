// native.dart
import 'package:budget/database/tables.dart';
import 'package:budget/kerb/kerb_backup.dart';
import 'package:budget/kerb/kerb_store.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:drift/drift.dart';
import 'dart:io';

Future<FinanceDatabase> constructDb(String dbName,
    {Uint8List? initialDataWeb}) async {
  if (dbName == 'db') await _swapInRestoredDB();
  // the LazyDatabase util lets us find the right location for the file async.
  final db = LazyDatabase(() async {
    // put the database file, called db.sqlite here, into the documents folder
    // for your app.
    final dbFolder = await getApplicationDocumentsDirectory();
    final file = File(p.join(dbFolder.path, dbName + '.sqlite'));
    // return NativeDatabase(file);
    QueryExecutor foregroundExecutor = NativeDatabase(file);
    QueryExecutor backgroundExecutor = NativeDatabase.createInBackground(file);
    return MultiExecutor(read: foregroundExecutor, write: backgroundExecutor);
  });
  return FinanceDatabase(db);
}

Future<DBFileInfo> getCurrentDBFileInfo() async {
  Uint8List dbFileBytes;
  late Stream<List<int>> mediaStream;

  final dbFolder = await getApplicationDocumentsDirectory();
  final dbFile = File(p.join(dbFolder.path, 'db.sqlite'));
  //print("FILE SIZE:" + (dbFile.lengthSync() / 1e+6).toString());
  dbFileBytes = await dbFile.readAsBytes();
  mediaStream = Stream.value(List<int>.from(dbFileBytes));

  return DBFileInfo(dbFileBytes, mediaStream);
}

Future overwriteDefaultDB(Uint8List dataStore) async {
  // Kerb: the open database isn't touched. The backup is written in full next
  // to it, then renamed, and takes its place on the next launch. Closing the
  // app at any point leaves either the old data or the restored data.
  final File restored = await _restoredDB();
  final File part = File(restored.path + '.part');
  await part.writeAsBytes(dataStore, flush: true);
  await part.rename(restored.path);
  // we need to be able to sync with others after the restore
  await sharedPreferences.setString("dateOfLastSyncedWithClient", "{}");
  await kerbMarkRestorePending(KerbStore.instance);
}

// Kerb: a complete backup waiting to replace the database.
Future<File> _restoredDB() async => File(
    p.join((await getApplicationDocumentsDirectory()).path, 'db.restore'));

Future<void> _swapInRestoredDB() async {
  final File restored = await _restoredDB();
  if (!await restored.exists()) return;
  // Marked before the swap, so Kerb's own state is always restored with it.
  if (!await kerbRestorePending(KerbStore.instance)) {
    await kerbMarkRestorePending(KerbStore.instance);
  }
  final String db = p.join(p.dirname(restored.path), 'db.sqlite');
  // Left by a write that was cut off; it belongs to the old database.
  final File journal = File(db + '-journal');
  if (await journal.exists()) await journal.delete();
  await restored.rename(db);
}

Future<void> discardRestoredDB() async {
  final File restored = await _restoredDB();
  if (await restored.exists()) await restored.delete();
}
