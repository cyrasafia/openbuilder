import '../../domain/models.dart';

class ProjectIdentityIndex {
  final Map<String, String> currentByPath;
  final Map<String, String> legacyToCurrent;
  const ProjectIdentityIndex(this.currentByPath, this.legacyToCurrent);
}

bool isNewerProjectIdentity(ProjectModel a, ProjectModel b) {
  if (a.created != b.created) return a.created > b.created;
  return a.id.compareTo(b.id) < 0;
}

ProjectIdentityIndex? buildProjectIdentityIndex(List<ProjectModel> projects) {
  final byPath = <String, List<ProjectModel>>{};
  for (final p in projects) {
    if (p.canonical.isEmpty) continue;
    byPath.putIfAbsent(p.canonical, () => []).add(p);
  }
  final currentByPath = <String, String>{};
  final legacyToCurrent = <String, String>{};
  byPath.forEach((path, rows) {
    if (rows.length < 2) return;
    var current = rows.first;
    for (final r in rows) {
      if (isNewerProjectIdentity(r, current)) current = r;
    }
    currentByPath[path] = current.id;
    for (final r in rows) {
      if (r.id != current.id) legacyToCurrent[r.id] = current.id;
    }
  });
  if (legacyToCurrent.isEmpty) return null;
  return ProjectIdentityIndex(currentByPath, legacyToCurrent);
}

String normalizeProjectId(ProjectIdentityIndex? index, String id) =>
    index == null ? id : (index.legacyToCurrent[id] ?? id);

List<ProjectModel> dedupeProjectsByIdentity(List<ProjectModel> projects) {
  final best = <String, ProjectModel>{};
  final unkeyed = <ProjectModel>[];
  for (final p in projects) {
    if (p.canonical.isEmpty) {
      unkeyed.add(p);
      continue;
    }
    final cur = best[p.canonical];
    if (cur == null || isNewerProjectIdentity(p, cur)) best[p.canonical] = p;
  }
  return [...best.values, ...unkeyed];
}
