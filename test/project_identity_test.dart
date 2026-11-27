import 'package:flutter_test/flutter_test.dart';
import 'package:open_builder/core/connection/connection_profile.dart';
import 'package:open_builder/core/net/dio_factory.dart';
import 'package:open_builder/core/session/project_identity.dart';
import 'package:open_builder/core/session/server_store.dart';
import 'package:open_builder/data/api/opencode_client.dart';
import 'package:open_builder/domain/models.dart';

OpencodeClient _fakeClient() => OpencodeClient(dioFor(const ConnectionProfile(
      id: 't',
      name: 'test',
      address: 'http://127.0.0.1:9',
      username: 'opencode',
      password: '',
    )));

const _oldId = '32c3c0c4e11ed401fb4240211e792bfa39a2497f';
const _newId = 'fe4862dd5b6047c2b0ef345661dc1b50f3ca9bc9';
const _biPath = '/home/cyrasafia/projects/PRD&文档/BI平台1.0';

ProjectModel _project({
  required String id,
  required String canonical,
  required int created,
}) =>
    ProjectModel(id: id, canonical: canonical, created: created);

SessionModel _session({
  required String id,
  required String projectID,
  required String directory,
  required int updated,
  int? archived,
}) {
  final time = <String, dynamic>{'updated': updated};
  if (archived != null) time['archived'] = archived;
  return SessionModel.fromJson({
    'id': id,
    'projectID': projectID,
    'directory': directory,
    'title': 't',
    'time': time,
  });
}

void main() {
  group('pure functions', () {
    test('isNewerProjectIdentity compares created, tie breaks by id (PI-1)', () {
      final a = _project(id: 'aaa', canonical: '/p', created: 100);
      final b = _project(id: 'bbb', canonical: '/p', created: 200);
      final a2 = _project(id: 'aaa', canonical: '/p', created: 200);
      expect(isNewerProjectIdentity(b, a), isTrue);
      expect(isNewerProjectIdentity(a, b), isFalse);
      expect(isNewerProjectIdentity(a2, b), isTrue);
      expect(isNewerProjectIdentity(b, a2), isFalse);
    });

    test('buildProjectIdentityIndex returns null without splits (PI-2)', () {
      final rows = [
        _project(id: 'p1', canonical: '/a', created: 1),
        _project(id: 'p2', canonical: '/b', created: 2),
      ];
      expect(buildProjectIdentityIndex(rows), isNull);
    });

    test('buildProjectIdentityIndex maps split paths, skips empty canonical (PI-3)',
        () {
      final rows = [
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
        _project(id: 'g1', canonical: '', created: 50),
        _project(id: 'g2', canonical: '', created: 60),
        _project(id: 'solo', canonical: '/solo', created: 10),
      ];
      final idx = buildProjectIdentityIndex(rows)!;
      expect(idx.currentByPath, {_biPath: _newId});
      expect(idx.legacyToCurrent, {_oldId: _newId});
    });

    test('normalizeProjectId passes through unknown and current ids (PI-4)', () {
      final rows = [
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ];
      final idx = buildProjectIdentityIndex(rows)!;
      expect(normalizeProjectId(idx, _oldId), _newId);
      expect(normalizeProjectId(idx, _newId), _newId);
      expect(normalizeProjectId(idx, 'unknown'), 'unknown');
      expect(normalizeProjectId(null, _oldId), _oldId);
    });

    test('dedupeProjectsByIdentity keeps current row, passes empty canonical (PI-5)',
        () {
      final rows = [
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: 'other', canonical: '/other', created: 10),
        _project(id: _newId, canonical: _biPath, created: 200),
        _project(id: 'g1', canonical: '', created: 1),
        _project(id: 'g2', canonical: '', created: 2),
      ];
      final out = dedupeProjectsByIdentity(rows);
      expect(out.map((p) => p.id), [_newId, 'other', 'g1', 'g2']);
    });

    test('three-generation split folds all legacy ids to newest row (PI-6)', () {
      final rows = [
        _project(id: 'gen1', canonical: _biPath, created: 100),
        _project(id: 'gen2', canonical: _biPath, created: 200),
        _project(id: 'gen3', canonical: _biPath, created: 300),
      ];
      final idx = buildProjectIdentityIndex(rows)!;
      expect(idx.currentByPath, {_biPath: 'gen3'});
      expect(idx.legacyToCurrent, {'gen1': 'gen3', 'gen2': 'gen3'});
      final out = dedupeProjectsByIdentity(rows);
      expect(out.map((p) => p.id), ['gen3']);
      for (final id in ['gen1', 'gen2']) {
        expect(normalizeProjectId(idx, id), 'gen3');
      }
    });
  });

  group('ServerStore integration', () {
    test('uniqueProjects collapses duplicate canonical rows (S1)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      expect(store.projects.length, 2);
      expect(store.uniqueProjects.map((p) => p.id), [_newId]);
      store.dispose();
    });

    test('sessionsOfProject merges sessions under legacy pid (S2)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      store.upsertSessionForTesting(_session(
          id: 's1', projectID: _oldId, directory: _biPath, updated: 1000));
      store.upsertSessionForTesting(_session(
          id: 's2', projectID: _newId, directory: _biPath, updated: 2000));
      final merged = store.sessionsOfProject(_newId);
      expect(merged.map((s) => s.id).toSet(), {'s1', 's2'});
      expect(store.sessionsOfProject(_oldId).map((s) => s.id).toSet(),
          {'s1', 's2'});
      store.dispose();
    });

    test('projectOrderKey folds legacy row activity and watermark (S3)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      store.upsertSessionForTesting(_session(
          id: 's1', projectID: _oldId, directory: _biPath, updated: 5000));
      expect(store.projectOrderKey(_newId), 5000);
      store.upsertSessionForTesting(_session(
          id: 's2', projectID: _newId, directory: _biPath, updated: 9000));
      expect(store.projectOrderKey(_newId), 9000);
      store.upsertSessionForTesting(_session(
          id: 's2',
          projectID: _newId,
          directory: _biPath,
          updated: 9000,
          archived: 9500));
      expect(store.projectOrderKey(_newId), 5000);
      store.upsertSessionForTesting(_session(
          id: 's1',
          projectID: _oldId,
          directory: _biPath,
          updated: 5000,
          archived: 9500));
      expect(store.projectOrderKey(_newId), 9000);
      store.dispose();
    });

    test('projectOrderKey watermark falls back to legacy-only history (S3b)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      store.upsertSessionForTesting(_session(
          id: 's1',
          projectID: _oldId,
          directory: _biPath,
          updated: 5000,
          archived: 9500));
      expect(store.projectOrderKey(_newId), 5000);
      expect(store.projectOrderKey(_oldId), 5000);
      store.dispose();
    });

    test('normalizedProjectId resolves legacy route ids at entry (S4)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      expect(store.normalizedProjectId(_oldId), _newId);
      expect(store.normalizedProjectId(_newId), _newId);
      expect(store.normalizedProjectId('unknown'), 'unknown');
      store.dispose();
    });

    test('no-split projects keep existing behavior (S5)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting(const [
        ProjectModel(id: 'alpha', canonical: '/home/dev/alpha', created: 1),
        ProjectModel(id: 'beta', canonical: '/work/beta', created: 2),
      ]);
      store.upsertSessionForTesting(_session(
          id: 'sa', projectID: 'alpha', directory: '/home/dev/alpha', updated: 700));
      expect(store.uniqueProjects.length, 2);
      expect(store.normalizedProjectId('alpha'), 'alpha');
      expect(store.sessionsOfProject('alpha').map((s) => s.id), ['sa']);
      expect(store.projectOrderKey('alpha'), 700);
      store.dispose();
    });

    test('workspace inference seeds current row from legacy pid sessions (D5)',
        () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      store.upsertSessionForTesting(_session(
          id: 'w1',
          projectID: _oldId,
          directory: '$_biPath-wt',
          updated: 1000));
      store.inferWorkspaceForTesting();
      expect(store.workspaceEnabled(_newId), isTrue);
      store.dispose();
    });

    test('worktree label resolves merged sessions consistently (S9b)', () {
      final store = ServerStore()..client = _fakeClient();
      store.setProjectsForTesting([
        _project(id: _oldId, canonical: _biPath, created: 100),
        _project(id: _newId, canonical: _biPath, created: 200),
      ]);
      store.upsertSessionForTesting(_session(
          id: 'm1', projectID: _newId, directory: _biPath, updated: 1000));
      store.upsertSessionForTesting(_session(
          id: 'w1',
          projectID: _oldId,
          directory: '$_biPath-wt',
          updated: 1000));
      expect(store.worktreeDisplayOf(store.sessionById('w1')!), isNotEmpty);
      expect(store.worktreeDisplayOf(store.sessionById('m1')!), isNotEmpty);
      store.dispose();
    });
  });
}
