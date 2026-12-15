import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import 'package:webvault/core/database/app_database.dart';

class _StubDatabase implements Database {
  bool open = true;
  int closeCalls = 0;

  @override
  bool get isOpen => open;

  @override
  Future<void> close() async {
    closeCalls++;
    open = false;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('AppDatabase produksi menjaga handle singleInstance tetap terbuka pada close()', () async {
    final handles = <_StubDatabase>[];
    final appDb = AppDatabase(
      databasesPathResolver: () async => '/data/user/0/com.webvault.app/databases',
      databaseOpener: (path) async {
        expect(path, endsWith('webvault.db'));
        final h = _StubDatabase();
        handles.add(h);
        return h;
      },
    );

    final opened = await appDb.database;
    expect(handles, hasLength(1));
    expect(opened.isOpen, isTrue);

    // Tanpa force: true, handle fisik singleInstance tidak ditutup agar isolate lain
    // dalam proses Android yang sama tidak terkena database_closed.
    await appDb.close();
    expect(handles.single.closeCalls, 0);
    expect(handles.single.isOpen, isTrue);

    // Force close tetap menutup handle fisik secara eksplisit.
    final reopened = await appDb.reopen();
    expect(handles, hasLength(2));
    await appDb.close(force: true);
    expect(reopened.isOpen, isFalse);
    expect(handles.last.closeCalls, 1);
  });

  test('AppDatabase pathOverride menutup DB saat close() dan reopen() membuka ulang', () async {
    var openCount = 0;
    late _StubDatabase lastHandle;
    final testDb = AppDatabase(
      pathOverride: ':memory:',
      databaseOpener: (_) async {
        openCount++;
        lastHandle = _StubDatabase();
        return lastHandle;
      },
    );

    final first = await testDb.database;
    expect(openCount, 1);
    expect(identical(await testDb.database, first), isTrue);

    await testDb.close();
    expect(lastHandle.closeCalls, 1);
    expect(lastHandle.isOpen, isFalse);

    final reopened = await testDb.reopen();
    expect(openCount, 2);
    expect(identical(reopened, first), isFalse);
    expect(reopened.isOpen, isTrue);
  });
}
