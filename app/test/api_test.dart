import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ironbandit/data/api.dart';
import 'package:ironbandit/data/db.dart';
import 'package:ironbandit/data/models.dart';
import 'package:ironbandit/data/plan_csv.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late DateTime now;
  late Api api;

  setUp(() {
    now = DateTime(2026, 10, 28, 18); // a Wednesday
    api = Api(prepare(sqlite3.openInMemory()), clock: () => now);
  });

  Future<Exercise> ex(String name, {bool cardio = false}) =>
      api.createExercise(ExerciseInput(name: name, category: cardio ? 'Cardio' : 'Push', isCardio: cardio));

  Future<LogEntry> logSets(Exercise e, DateTime day, List<(int, double?)> sets) async {
    var log = await api.addLog(e.id, day);
    for (final (reps, kg) in sets) {
      log = await api.addSet(log.id, reps, kg);
    }
    return log;
  }

  test('starter exercises are added once, in the device language', () async {
    api.seedExercises(german: true);
    final list = await api.exercises();
    expect(list.map((e) => e.name), contains('Bankdrücken'));
    for (final e in list) {
      await api.deleteExercise(e.id);
    }
    api.seedExercises(german: true);
    expect(await api.exercises(), isEmpty);
  });

  test('exercise names are unique, renaming renames the history', () async {
    final bench = await ex('Bench');
    await expectLater(ex('bench'), throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)));
    await logSets(bench, now, [(8, 60)]);
    await api.updateExercise(bench.id, const ExerciseInput(name: 'Bench Press'));
    expect((await api.logs(now)).single.exerciseName, 'Bench Press');
  });

  test('sets are numbered, deleting renumbers, totals add up', () async {
    final bench = await ex('Bench');
    var log = await logSets(bench, now, [(10, 50), (8, 60), (6, 70)]);
    expect(log.sets.map((s) => s.setNumber), [1, 2, 3]);
    log = await api.deleteSet(log.id, log.sets.first.id);
    expect(log.sets.map((s) => (s.setNumber, s.reps)), [(1, 8), (2, 6)]);
    log = await api.updateSet(log.id, log.sets.last.id, 5, 72.5);
    final run = await api.addLog((await ex('Run', cardio: true)).id, now);
    await api.setCardio(run.id, 30, 5.2);
    final t = await api.totals(now);
    expect((t.entries, t.sets, t.volumeKg, t.durationMin), (2, 2, 842.5, 30.0));
    expect((await api.logs(now)).last.isCardio, isTrue);
  });

  test('deleting an exercise keeps the history and drops it from plans', () async {
    final bench = await ex('Bench');
    final row = await ex('Row');
    await api.savePlan(null, 'Push', [(bench.id, 'slow'), (row.id, null)]);
    await logSets(bench, now, [(5, 100)]);
    expect(await api.plansWithExercise(bench.id), 1);
    await api.deleteExercise(bench.id);
    final log = (await api.logs(now)).single;
    expect((log.exerciseId, log.exerciseName, log.sets.length), (null, 'Bench', 1));
    expect((await api.plans()).single.items.map((i) => i.exercise.name), ['Row']);
  });

  test('last sets come from the latest earlier training', () async {
    final bench = await ex('Bench');
    await logSets(bench, DateTime(2026, 10, 20), [(10, 50)]);
    await logSets(bench, DateTime(2026, 10, 24), [(8, 60), (8, 60)]);
    final today = await api.addLog(bench.id, now);
    final last = await api.lastSets(bench.id, excludeLogId: today.id);
    expect((last.day, last.sets.length), (DateTime(2026, 10, 24), 2));
  });

  test('note per exercise, empty removes it', () async {
    final bench = await ex('Bench');
    await api.setExerciseNote(bench.id, ' seat 4 ');
    expect((await api.exercise(bench.id)).note, 'seat 4');
    await api.setExerciseNote(bench.id, '  ');
    expect((await api.exercise(bench.id)).note, isNull);
  });

  test('workout: start, join, done, finish', () async {
    final bench = await ex('Bench');
    final row = await ex('Row');
    final push = await api.savePlan(null, 'Push', [(bench.id, null)]);
    final pull = await api.savePlan(null, 'Pull', [(row.id, null)]);
    var w = await api.startPlan(push);
    now = now.add(const Duration(minutes: 5));
    w = await api.startPlan(pull);
    expect((w.name, w.entries.length), ('Push + Pull', 2));
    final extra = await api.addLog((await ex('Dips')).id, now);
    w = (await api.activeWorkout())!;
    expect(w.entries.last.log.id, extra.id);
    await api.setEntryDone(w.id, w.entries.first.log.id, true);
    expect((await api.activeWorkout())!.doneCount, 1);
    now = now.add(const Duration(minutes: 40));
    w = await api.finishWorkout(w.id);
    expect(w.durationSec, 45 * 60);
    expect(await api.activeWorkout(), isNull);
    expect((await api.workouts(now)).single.id, w.id);
  });

  test('cancelling a workout removes only empty exercises', () async {
    final bench = await ex('Bench');
    final row = await ex('Row');
    final plan = await api.savePlan(null, 'Full', [(bench.id, null), (row.id, null)]);
    final w = await api.startPlan(plan);
    await api.addSet(w.entries.first.log.id, 5, 80);
    expect(await api.cancelWorkout(w.id), 1);
    expect((await api.logs(now)).single.exerciseName, 'Bench');
    expect(await api.activeWorkout(), isNull);
  });

  test('an old unfinished workout counts as abandoned', () async {
    final plan = await api.savePlan(null, 'P', [((await ex('Bench')).id, null)]);
    await api.startPlan(plan);
    now = now.add(const Duration(hours: 13));
    expect(await api.activeWorkout(), isNull);
  });

  test('week: trained days, goal and volume against last week', () async {
    final bench = await ex('Bench');
    await logSets(bench, DateTime(2026, 10, 20), [(10, 50)]); // last week
    await logSets(bench, DateTime(2026, 10, 26), [(10, 60)]); // Monday
    await logSets(bench, now, [(10, 60)]);
    await api.addLog(bench.id, DateTime(2026, 10, 29)); // empty: not a workout
    await api.setWeeklyGoal(3);
    final w = await api.week();
    expect(w.days.first.date, DateTime(2026, 10, 26));
    expect([for (final d in w.days) d.trained], [true, false, true, false, false, false, false]);
    expect((w.sessions, w.goal, w.volumeKg, w.prevVolumeKg, w.prevSessions), (2, 3, 1200.0, 500.0, 1));
    expect(w.volumeChangePct, 140);
  });

  test('stagnation needs 3 recent sessions without any progress', () async {
    final bench = await ex('Bench');
    final squat = await ex('Squat');
    final row = await ex('Row');
    for (final (i, d) in [1, 8, 15].indexed) {
      await logSets(bench, DateTime(2026, 10, d), [(8, 80)]);
      await logSets(squat, DateTime(2026, 10, d), [(8 + i, 100)]); // more reps = progress
      await logSets(row, DateTime(2026, 8, d), [(10, 50)]); // not trained for months
    }
    final s = await api.stagnating();
    // since the first of the sessions (Oct 1) until today (Oct 28)
    expect(s.map((e) => (e.exerciseName, e.weeks, e.byWeight, e.value)), [('Bench', 4, true, 80.0)]);
  });

  test('week after the spring clock change compares the same days', () async {
    now = DateTime(2027, 3, 31, 18); // Wednesday after the change on Sunday, March 28
    final bench = await ex('Bench');
    await logSets(bench, DateTime(2027, 3, 21), [(10, 40)]); // Sunday before last week
    await logSets(bench, DateTime(2027, 3, 22), [(10, 50)]); // Monday of last week
    await logSets(bench, DateTime(2027, 3, 29), [(10, 60)]);
    final w = await api.week();
    expect(w.days.first.date, DateTime(2027, 3, 29));
    expect((w.sessions, w.volumeKg, w.prevSessions, w.prevVolumeKg), (1, 600.0, 1, 500.0));
  });

  test('weight: one value per day, trend over 7 days', () async {
    await api.logWeight(82, day: DateTime(2026, 10, 18));
    await api.logWeight(81.5);
    await api.logWeight(81.2);
    final h = await api.weightHistory();
    expect((h.entries.length, h.latest, h.start, h.trend), (2, 81.2, 82.0, -0.8));
  });

  test('plan CSV round trip creates missing exercises', () async {
    final bench = await ex('Bench');
    await api.savePlan(null, 'Push', [(bench.id, '=SUM(A1)'), ((await ex('Dips')).id, null)]);
    final csv = await api.exportPlansCsv();
    expect(csv, contains("'=SUM(A1)"));
    await api.deletePlan((await api.plans()).single.id);
    await api.deleteExercise((await api.exercises()).firstWhere((e) => e.name == 'Dips').id);
    final parsed = parsePlanCsv(csv);
    expect(await api.unknownExercises(parsed), {'Dips'});
    expect(await api.importPlans(parsed), 1);
    final plan = (await api.plans()).single;
    expect([for (final i in plan.items) (i.exercise.name, i.notes)], [('Bench', "'=SUM(A1)"), ('Dips', null)]);
  });

  test('shared plan CSV holds only that plan and imports again', () async {
    await api.savePlan(null, 'Push', [((await ex('Bench')).id, 'slow')]);
    await api.savePlan(null, 'Pull', [((await ex('Rows')).id, null)]);
    final push = (await api.plans()).firstWhere((p) => p.name == 'Push');
    final parsed = parsePlanCsv(api.planCsv(push));
    expect([for (final p in parsed.plans) p.name], ['Push']);
    expect(await api.importPlans(parsed), 1);
    expect((await api.plans()).where((p) => p.name == 'Push').length, 2);
  });

  test('shared plan file name keeps only safe characters', () {
    expect(sharedPlanFileName('Push Day / Ober-körper'), 'ironbandit_plan_Push_Day_Ober_körper.csv');
    expect(sharedPlanFileName('../..'), 'ironbandit_plan.csv');
  });

  test('backup restores everything and keeps the device theme', () async {
    final bench = await ex('Bench');
    final plan = await api.savePlan(null, 'Push', [(bench.id, null)]);
    final w = await api.startPlan(plan);
    await api.addSet(w.entries.single.log.id, 5, 100);
    await api.logWeight(80);
    await api.setRestSeconds(120);
    await api.setThemeMode('dark');
    final backup = await api.exportBackup();
    expect(utf8.decode(backup), isNot(contains('"theme"')));

    await api.deleteAllData(german: false);
    expect(await api.logs(now), isEmpty);
    expect(api.themeMode, 'dark');
    expect((await api.exercises()).map((e) => e.name), contains('Bench Press'));

    await api.setThemeMode('light');
    await api.importBackup(backup);
    expect((await api.logs(now)).single.sets.single.weightKg, 100);
    expect((await api.activeWorkout())!.entries.length, 1);
    expect((await api.settings()).restSeconds, 120);
    expect(api.themeMode, 'light');
  });

  test('invalid or newer backups are rejected without changes', () async {
    await ex('Bench');
    for (final (bytes, status) in [
      (utf8.encode('nope'), 422),
      (utf8.encode('{"format":"macrobandit-backup"}'), 422),
      (utf8.encode('{"format":"$backupFormat","schemaVersion":${schemaVersion + 1}}'), 426),
      (utf8.encode('{"format":"$backupFormat","sets":[{"id":1,"log_id":99,"set_number":1,"reps":1}]}'), 422),
    ]) {
      await expectLater(
        api.importBackup(bytes),
        throwsA(isA<ApiException>().having((e) => e.status, 'status', status)),
      );
    }
    expect((await api.exercises()).single.name, 'Bench');
  });

  test('CSV export neutralizes formulas', () async {
    await logSets(await ex('=Evil'), now, [(5, 10)]);
    expect(utf8.decode(await api.exportCsv(german: true)), contains("'=Evil"));
  });

  test('history CSV of the web app is imported once', () async {
    await ex('Bankdrücken');
    const web =
        '=== BENUTZERDATEN ===\r\n'
        'Benutzername,E-Mail,Registriert am,Wochenziel (Workouts)\r\n'
        'geri,g@example.org,01.05.2026 10:00,5\r\n'
        '\r\n'
        '=== TRAININGSTAGEBUCH ===\r\n'
        'Datum,Übung,Satz,Wiederholungen,Gewicht (kg),Dauer (min),Distanz (km),Notizen\r\n'
        '27.10.2026,Bankdrücken,1,10,60.0,,,\r\n'
        '27.10.2026,Bankdrücken,2,8,62.5,,,\r\n'
        '27.10.2026,Laufen,,,,30.0,5.2,\r\n'
        "27.10.2026,'=Evil,1,5,,,,\r\n"
        '20.10.2026,Bankdrücken,1,10,57.5,,,\r\n'
        '\r\n'
        '=== GEWICHTSVERLAUF ===\r\n'
        'Datum,Gewicht (kg)\r\n'
        '27.10.2026,81.5\r\n'
        '20.10.2026,82.0\r\n';
    final r = await api.importHistoryCsv(utf8.encode(web));
    expect((r.logs, r.sets, r.weights, r.newExercises, r.skipped), (4, 4, 2, 2, 0));
    final day = await api.logs(DateTime(2026, 10, 27));
    expect(day.map((l) => (l.exerciseName, l.sets.length, l.isCardio)), [
      ('Bankdrücken', 2, false),
      ('Laufen', 0, true),
      ('=Evil', 1, false),
    ]);
    expect(day.first.sets.last.weightKg, 62.5);
    expect((day[1].durationMin, day[1].distanceKm), (30.0, 5.2));
    expect((await api.settings()).weeklyGoal, 5);
    expect((await api.importHistoryCsv(utf8.encode(web))).logs, 0);
    // this app's own export reads back too
    final again = await api.importHistoryCsv(await api.exportCsv(german: false));
    expect((again.logs, again.skipped), (0, 4));
    await expectLater(
      api.importHistoryCsv(utf8.encode('plan_name,exercise_name,order_index\n')),
      throwsA(isA<ApiException>()),
    );
  });

  test('profile: name and picture stay on the device', () async {
    final dir = Directory.systemTemp.createTempSync('ib');
    addTearDown(() => dir.deleteSync(recursive: true));
    api = Api(prepare(sqlite3.openInMemory()), filesDir: dir.path, clock: () => now);
    await api.setName('  Roland ');
    var p = await api.setAvatar(Uint8List.fromList([1, 2, 3]), 'png');
    expect(p.name, 'Roland');
    expect(File(p.avatarPath!).readAsBytesSync(), [1, 2, 3]);
    final backup = utf8.decode(await api.exportBackup());
    expect(backup, contains('Roland'));
    expect(backup, isNot(contains('avatar')));
    await api.importBackup(utf8.encode(backup));
    expect((await api.profile()).avatarPath, p.avatarPath);
    await api.deleteAllData(german: true);
    p = await api.profile();
    expect((p.name, p.avatarPath), ('', null));
    expect(dir.listSync(), isEmpty);
  });

  test('search folding', () {
    expect(foldText('Rudergerät Übung ß'), 'rudergerat ubung s');
  });

  Future<Exercise> pull(String name, String equipment, [String? muscle]) => api.createExercise(
    ExerciseInput(name: name, category: 'Pull', equipment: equipment, muscleGroup: muscle),
  );

  test('machine taken: switch for today, remembered, back to the plan', () async {
    final lat = await pull('Lat Pulldown', 'Machine', 'Back');
    await pull('Pull-up', 'Bodyweight', 'Back');
    final row = await pull('Cable Row', 'Machine');
    await pull('Curl', 'Dumbbell');
    final bench = await ex('Bench');
    await ex('Run', cardio: true);
    final plan = await api.savePlan(null, 'Back', [(lat.id, null), (bench.id, null)]);
    var w = await api.startPlan(plan);
    final entry = w.entries.first.log;

    // same muscle group first, then other equipment; nothing in the workout, no cardio
    var alt = await api.alternatives(w.id, entry.id);
    expect(alt.map((a) => a.exercise.name), ['Pull-up', 'Curl', 'Cable Row']);

    w = await api.swapExercise(w.id, entry.id, row.id);
    expect((w.entries.first.log.exerciseName, w.entries.first.swappedFrom), ('Cable Row', 'Lat Pulldown'));
    expect((await api.plans()).single.items.first.exercise.name, 'Lat Pulldown');
    alt = await api.alternatives(w.id, entry.id);
    expect(alt.map((a) => (a.exercise.name, a.planned)), [('Lat Pulldown', true), ('Pull-up', false), ('Curl', false)]);

    // back to the plan; next time the remembered switch comes first
    w = await api.swapExercise(w.id, entry.id, lat.id);
    expect((w.entries.first.log.exerciseName, w.entries.first.swappedFrom), ('Lat Pulldown', null));
    alt = await api.alternatives(w.id, entry.id);
    expect(alt.map((a) => (a.exercise.name, a.swaps)), [('Cable Row', 1), ('Pull-up', 0), ('Curl', 0)]);
    expect(((await api.exercise(lat.id)).useCount, (await api.exercise(row.id)).useCount), (1, 0));

    // the switch survives a backup
    final other = Api(prepare(sqlite3.openInMemory()), clock: () => now);
    await other.importBackup(await api.exportBackup());
    expect((await other.alternatives(w.id, entry.id)).first.swaps, 1);

    // with values logged only "later" is left
    await api.addSet(entry.id, 10, 50);
    await expectLater(
      api.swapExercise(w.id, entry.id, row.id),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 409)),
    );
    w = await api.postponeEntry(w.id, entry.id);
    expect(w.entries.map((e) => e.log.exerciseName), ['Bench', 'Lat Pulldown']);
  });

  test('history of an exercise: trainings oldest first and records', () async {
    final bench = await ex('Bench');
    await logSets(bench, DateTime(2026, 10, 1), [(10, 60), (8, 70)]);
    await logSets(bench, DateTime(2026, 10, 8), [(5, 80), (15, 50)]);
    await api.addLog(bench.id, DateTime(2026, 10, 9)); // empty: no training
    await logSets(bench, DateTime(2026, 10, 15), [(5, 80)]); // equal: the record stays on Oct 8
    final h = await api.exerciseHistory(bench.id);
    expect(h.sessions.map((s) => (s.day.day, s.topWeight, s.volume)), [
      (1, 70.0, 1160.0),
      (8, 80.0, 1150.0),
      (15, 80.0, 400.0),
    ]);
    expect((h.heaviest!.value, h.heaviest!.reps, h.heaviest!.day.day), (80.0, 5, 8));
    expect(h.oneRepMax!.value, 93.3); // 80 × (1 + 5/30); 15 reps are too many to count
    expect((h.mostReps!.value, h.mostReps!.day.day), (15.0, 8));
    expect((h.bestVolume!.value, h.bestVolume!.day.day), (1160.0, 1));
    expect(h.longest, isNull);

    final run = await ex('Run', cardio: true);
    final r = await api.addLog(run.id, DateTime(2026, 10, 2));
    await api.setCardio(r.id, 30, 5.5);
    final rh = await api.exerciseHistory(run.id);
    expect((rh.sessions.length, rh.longest!.value, rh.farthest!.value, rh.heaviest), (1, 30.0, 5.5, null));
  });

  test('starter exercises of 2.0 get their muscle group once, user values stay', () async {
    api.seedExercises(german: true);
    final db = prepare(sqlite3.openInMemory());
    final old = Api(db, clock: () => now)..seedExercises(german: true);
    // as after 2.0: starters without muscle group, one set by the user
    db.execute('UPDATE exercises SET muscle_group = NULL');
    db.execute("UPDATE exercises SET muscle_group = 'Lats' WHERE name = 'Klimmzüge'");
    db.execute("DELETE FROM settings WHERE key = 'muscles'");
    old.seedExercises(german: true);
    Future<String?> muscle(Api a, String name) async =>
        (await a.exercises()).firstWhere((e) => e.name == name).muscleGroup;
    expect(
      (await muscle(old, 'Latzug'), await muscle(old, 'Klimmzüge'), await muscle(old, 'Laufen')),
      ('Rücken', 'Lats', null),
    );
    expect(await muscle(api, 'Latzug'), 'Rücken'); // new database: right away
  });

  test('a database of 2.0 gets the tables for "machine taken"', () {
    // the two 2.0 tables the change touches
    final db = sqlite3.openInMemory()
      ..execute('CREATE TABLE exercises (id INTEGER PRIMARY KEY, name TEXT NOT NULL)')
      ..execute(
        'CREATE TABLE workout_entries (id INTEGER PRIMARY KEY, workout_id INTEGER NOT NULL, '
        'log_id INTEGER NOT NULL, position INTEGER NOT NULL, done INTEGER NOT NULL DEFAULT 0)',
      )
      ..execute('INSERT INTO workout_entries (workout_id, log_id, position) VALUES (1, 1, 1)')
      ..userVersion = 1;
    prepare(db);
    expect(db.userVersion, 2);
    expect(db.select('SELECT swapped_from FROM workout_entries').single['swapped_from'], isNull);
    expect(db.select('SELECT COUNT(*) n FROM swaps').single['n'], 0);
  });
}
