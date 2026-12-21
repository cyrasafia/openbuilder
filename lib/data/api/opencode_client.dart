import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/net/file_downloader.dart';
import '../../core/net/net_error.dart';
import '../../core/net/raw_download.dart'
    if (dart.library.html) '../../core/net/raw_download_web.dart'
    as raw_download;
import '../../domain/models.dart';

class MessagesPage {
  final List<SessionMessage> entries;
  final String? olderCursor;
  final String? newerCursor;
  const MessagesPage(this.entries, this.olderCursor, this.newerCursor);
}

class LatestMessageSummary {
  final int? at;
  final SessionMessage? message;
  const LatestMessageSummary({this.at, this.message});
}

class ShellRunResult {
  final int? exit;
  final String output;
  const ShellRunResult(this.exit, this.output);
}

/// worktree 健康探测三态（design-worktree-shell-rescue §1.2）。
enum WorktreeHealth { ok, broken, unknown }

/// DELETE /api/worktree 的空壳/目录消失错误判别（design-worktree-shell-rescue
/// §3.1）：`_tag`（旧形状读 `name`，双读兼容）+ message 前缀双条件。两型错误体
/// 同型；网络错/其他 400（含脏检 forceRequired 形状）不命中——连探测也不发。
bool isWorktreeUnavailableError(Object e) {
  if (e is OperationException) e = e.cause;
  if (e is! DioException) return false;
  final data = e.response?.data;
  if (data is! Map) return false;
  final tag = (data['_tag'] ?? data['name'])?.toString();
  if (tag != 'WorktreeError') return false;
  final inner = data['data'];
  final message = inner is Map ? inner['message']?.toString() : null;
  return message != null &&
      message.startsWith('Worktree directory unavailable:');
}

class ShellOutputPage {
  final String output;
  final int? cursor;
  final int? size;
  final bool truncated;
  const ShellOutputPage(this.output, this.cursor, this.size, this.truncated);
}

class VcsBaseInfo {
  final String name;
  final String ref;
  final String source;
  const VcsBaseInfo({required this.name, required this.ref, required this.source});
}

class HealthInfo {
  final bool healthy;
  final String version;

  const HealthInfo({required this.healthy, required this.version});

  factory HealthInfo.fromJson(Map<String, dynamic> j) => HealthInfo(
        healthy: j['healthy'] != false,
        version: (j['version'] ?? '').toString(),
      );
}

class OpencodeClient {
  final Dio dio;
  OpencodeClient(this.dio);

  static const int _defaultListLimit = 1000;

  Map<String, dynamic> _locationQuery(String? directory) =>
      directory == null || directory.isEmpty
          ? const {}
          : {'location[directory]': directory};

  Future<HealthInfo> health() async {
    final r = await dio.get<dynamic>('/api/info');
    return HealthInfo.fromJson(_asMap(r.data));
  }

  Future<Map<String, dynamic>> info() async {
    final r = await dio.get<dynamic>('/api/info');
    return _asMap(r.data);
  }

  Future<ProjectModel?> currentLocationProject() async {
    final r = await dio.get<dynamic>('/api/location');
    final d = _asMap(r.data);
    final project = d['project'];
    if (project is! Map) return null;
    return ProjectModel.fromJson(project.cast<String, dynamic>());
  }

  Future<List<ProjectModel>> projects() async {
    final r = await dio.get<dynamic>('/api/project');
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => ProjectModel.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<ProjectModel> updateProject(
    String projectId, {
    String? canonical,
    String? name,
    bool updateIcon = false,
    String? iconUrl,
    String? iconOverride,
    String? iconColor,
  }) async {
    final body = <String, dynamic>{'projectID': projectId};
    if (canonical != null) body['canonical'] = canonical;
    if (name != null) body['name'] = name;
    if (updateIcon) {
      final icon = <String, dynamic>{};
      if (iconUrl != null) icon['url'] = iconUrl;
      if (iconOverride != null) icon['override'] = iconOverride;
      if (iconColor != null) icon['color'] = iconColor;
      body['icon'] = icon;
    }
    final r = await dio.patch<dynamic>('/api/project/$projectId', data: body);
    return ProjectModel.fromJson(_asMap(r.data));
  }

  Future<List<SessionModel>> sessions({
    String? directory,
    String? project,
    String? subpath,
    int limit = _defaultListLimit,
    String? search,
    String? parentID,
    bool? archived,
    bool filterArchived = true,
  }) async {
    final params = <String, dynamic>{'limit': limit};
    if (directory != null && directory.isNotEmpty) {
      params['directory'] = directory;
    }
    if (project != null && project.isNotEmpty) params['project'] = project;
    if (subpath != null && subpath.isNotEmpty) params['subpath'] = subpath;
    if (search != null && search.isNotEmpty) params['search'] = search;
    if (parentID != null) params['parentID'] = parentID;
    if (archived != null) params['archived'] = archived;
    final r = await dio.get<dynamic>('/api/session', queryParameters: params);
    final data = _asMap(r.data)['data'];
    final list = data is List ? data : const [];
    final rows = list
        .whereType<Map>()
        .map((e) => SessionModel.fromJson(e.cast<String, dynamic>()))
        .toList();
    return filterArchived ? rows.where((s) => !s.isArchived).toList() : rows;
  }

  Future<List<SessionModel>> sessionsForDirectory(String directory,
      {int limit = _defaultListLimit}) async {
    return sessions(directory: directory, limit: limit);
  }

  Future<SessionModel> sessionMeta(String sessionId) async {
    final r = await dio.get<dynamic>('/api/session/$sessionId');
    return SessionModel.fromJson(_dataMap(r.data));
  }

  Future<SessionModel> createSession(
    String directory, {
    String? title,
    String? agent,
    ModelRef? model,
  }) async {
    final body = <String, dynamic>{
      'location': {'directory': directory},
    };
    if (title != null && title.isNotEmpty) body['title'] = title;
    if (agent != null && agent.isNotEmpty) body['agent'] = agent;
    if (model != null) {
      final m = <String, dynamic>{
        'id': model.id,
        'providerID': model.providerID,
      };
      if (model.variant != null) m['variant'] = model.variant;
      body['model'] = m;
    }
    final r = await dio.post<dynamic>('/api/session', data: body);
    return SessionModel.fromJson(_dataMap(r.data));
  }

  Future<void> deleteSession(String sessionId) async {
    await dio.delete<dynamic>('/api/session/$sessionId');
  }

  Future<void> updateTitle(String sessionId, String title) async {
    await dio.patch<dynamic>(
      '/api/session/$sessionId',
      data: {'title': title},
    );
  }

  Future<void> markSessionViewed(String sessionId, int idle) async {
    await dio.post<dynamic>(
      '/api/session/$sessionId/view',
      data: {'idle': idle},
    );
  }

  Future<void> archiveSession(String sessionId) async {
    await dio.patch<dynamic>(
      '/api/session/$sessionId',
      data: {'archived': true},
    );
  }

  Future<void> promoteLegacyArchive(String sessionId) async {
    final r = await dio.get<dynamic>('/api/session/$sessionId');
    final meta = _dataMap(r.data)['metadata'];
    final merged = <String, dynamic>{
      if (meta is Map) ...meta.cast<String, dynamic>(),
    }..remove('archivedAt');
    await dio.patch<dynamic>(
      '/api/session/$sessionId',
      data: {'archived': true, 'metadata': merged},
    );
  }

  Future<Map<String, SessionStatusValue>> activeSessions() async {
    final r = await dio.get<dynamic>('/api/session/active');
    final d = _asMap(r.data)['data'];
    if (d is! Map) return const {};
    return d.map((k, v) => MapEntry(k.toString(),
        const SessionStatusValue('busy')));
  }

  Future<List<WorktreeInfo>> worktrees(String projectID) async {
    final r = await dio.get<dynamic>('/api/worktree',
        queryParameters: {'projectID': projectID});
    if (r.data is List) {
      return (r.data as List)
          .whereType<Map>()
          .map((e) => WorktreeInfo.fromJson(e.cast<String, dynamic>()))
          .toList();
    }
    return const [];
  }

  Future<WorktreeInfo> createWorktree(
    String projectID, {
    String? name,
    String? branch,
    String? from,
    String? directory,
  }) async {
    final body = <String, dynamic>{'projectID': projectID};
    if (name != null && name.isNotEmpty) body['name'] = name;
    if (branch != null && branch.isNotEmpty) body['branch'] = branch;
    if (from != null && from.isNotEmpty) body['from'] = from;
    if (directory != null && directory.isNotEmpty) body['directory'] = directory;
    final r = await dio.post<dynamic>('/api/worktree', data: body);
    return WorktreeInfo.fromJson(_asMap(r.data));
  }

  Future<void> removeWorktree(
    String projectID,
    String worktreeDir, {
    bool force = false,
  }) async {
    await dio.delete<dynamic>('/api/worktree', data: {
      'projectID': projectID,
      'directory': worktreeDir,
      'force': force,
    });
  }

  /// POST /api/worktree/refresh — 跨已知 checkout 根发现 + reconcile（清
  /// 「目录已消失」的库存死行，design-worktree-shell-rescue §3.2 收敛判据）。
  Future<void> refreshWorktrees(String projectID) async {
    await dio.post<dynamic>('/api/worktree/refresh',
        data: {'projectID': projectID});
  }

  /// DELETE /api/debug/location — evict 一个 warm location（204）。
  /// 端点在 pin spec 内（debug.location.evict，deepObject query）；server 升 pin
  /// 需 spec diff 回归（design-worktree-delete-location-evict §2）。directory
  /// 必填——server 端 requestRef 兜底 process.cwd()，裸调会误 evict server cwd。
  Future<void> evictLocation(String directory) async {
    await dio.delete<dynamic>('/api/debug/location',
        queryParameters: {'location[directory]': directory});
  }

  /// GET /api/debug/location — warm 集合的 directory 列表（裸数组，
  /// Location.PublicRef 仅 directory 字段）。
  Future<Set<String>> listWarmLocationDirectories() async {
    final r = await dio.get<dynamic>('/api/debug/location');
    if (r.data is! List) return const {};
    return (r.data as List)
        .whereType<Map>()
        .map((e) => e['directory']?.toString() ?? '')
        .where((d) => d.isNotEmpty)
        .toSet();
  }

  /// GET /api/shell?location[directory]= — 仅返回 running（design-shell-background C7）。
  Future<List<ShellInfo>> listShells(String directory) async {
    final r = await dio.get<dynamic>(
      '/api/shell',
      queryParameters: {'location[directory]': directory},
    );
    final data = _asMap(r.data)['data'];
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map((e) => ShellInfo.fromJson(e.cast<String, dynamic>()))
        .toList(growable: false);
  }

  /// GET /api/shell/{id}?location[directory]= — location-scoped（C7：缺 query
  /// 静默回落默认 location，显式带是正确性前提）。
  Future<ShellInfo> getShell(String id, String directory) async {
    final r = await dio.get<dynamic>(
      '/api/shell/$id',
      queryParameters: {'location[directory]': directory},
    );
    return ShellInfo.fromJson(_shellInfoMap(r.data));
  }

  Future<ShellOutputPage> getShellOutput(
    String id,
    String directory, {
    int? cursor,
    int? limit,
  }) async {
    final params = <String, dynamic>{'location[directory]': directory};
    if (cursor != null) params['cursor'] = cursor;
    if (limit != null) params['limit'] = limit;
    final r = await dio.get<dynamic>(
      '/api/shell/$id/output',
      queryParameters: params,
    );
    final data = _asMap(r.data)['data'];
    final d = data is Map ? data : const {};
    return ShellOutputPage(
      (d['output'] ?? '').toString(),
      _asInt(d['cursor']),
      _asInt(d['size']),
      d['truncated'] == true,
    );
  }

  /// DELETE /api/shell/{id} — 杀进程 + 删记录 + 删输出文件（C7，破坏性）。
  Future<void> deleteShell(String id, String directory) async {
    await dio.delete<dynamic>(
      '/api/shell/$id',
      queryParameters: {'location[directory]': directory},
    );
  }

  static int? _asInt(dynamic v) =>
      v is int ? v : (v is num ? v.toInt() : (v is String ? int.tryParse(v) : null));

  /// POST /api/shell 执行一次性命令至终态（design-worktree-branch-sync 的
  /// 分支挂载/清理通道）。轮询 GET /api/shell/{id}（300ms）至非 running，
  /// 读 /api/shell/{id}/output 累积输出，best-effort DELETE 清理。超时抛
  /// [TimeoutException]，端点缺失等异常原样上抛——调用方降级（挂载失败
  /// = 保持 server 默认 detached）。
  Future<ShellRunResult> runShell(
    String command, {
    String? cwd,
    int timeoutMs = 15000,
  }) async {
    final body = <String, dynamic>{
      'command': command,
      'timeout': timeoutMs,
      if (cwd != null && cwd.isNotEmpty) 'cwd': cwd,
    };
    final r = await dio.post<dynamic>('/api/shell', data: body);
    var info = _shellInfoMap(r.data);
    final id = (info['id'] ?? '').toString();
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while ((info['status'] ?? '') == 'running' &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final g = await dio.get<dynamic>('/api/shell/$id');
      final next = _shellInfoMap(g.data);
      if (next.isNotEmpty) info = next;
    }
    if ((info['status'] ?? '') == 'running') {
      throw TimeoutException('shell 未在 ${timeoutMs}ms 内退出: $command');
    }
    String output = '';
    try {
      final o = await dio.get<dynamic>('/api/shell/$id/output');
      final data = _asMap(o.data)['data'];
      if (data is Map) output = (data['output'] ?? '').toString();
    } finally {
      unawaited(dio
          .delete<dynamic>('/api/shell/$id')
          .then((_) {}, onError: (Object _) {}));
    }
    return ShellRunResult(
      info['exit'] is num ? (info['exit'] as num).toInt() : null,
      output,
    );
  }

  /// worktree 健康探测（design-worktree-shell-rescue §1.2）：只允许走 runShell
  /// 通道（POST /api/shell 不带 location——红线：location 请求对死/空壳目录是
  /// 建档燃料，一发一行）。exit 0 → ok（.git 在，文件/目录形态皆可）；exit ≠ 0
  /// → broken（shell 能起 = 目录在，test 失败 = .git 失——空壳确证，不可能
  /// 误报）；请求失败/超时/exit null → unknown（目录消失时 server 无法 spawn
  /// 返 500，与端点故障同状不可区分——消费方不得据此执行破坏性处置）。
  Future<WorktreeHealth> probeWorktreeHealth(String directory) async {
    try {
      final r = await runShell('test -e .git', cwd: directory, timeoutMs: 5000);
      if (r.exit == 0) return WorktreeHealth.ok;
      if (r.exit != null) return WorktreeHealth.broken;
      return WorktreeHealth.unknown;
    } catch (_) {
      return WorktreeHealth.unknown;
    }
  }

  Map<String, dynamic> _shellInfoMap(dynamic raw) {
    final data = _asMap(raw)['data'];
    if (data is Map) return data.cast<String, dynamic>();
    return const {};
  }

  Future<List<CommandInfo>> getMergedCommands({String? directory}) async {
    final results = await Future.wait([
      _try(() async {
        final r = await dio.get<dynamic>('/api/command',
            queryParameters: _locationQuery(directory));
        return _dataList(r.data);
      }),
      _try(() async {
        final r = await dio.get<dynamic>('/api/skill',
            queryParameters: _locationQuery(directory));
        return _dataList(r.data);
      }),
    ]);
    final out = <CommandInfo>[];
    for (final e in results[0]) {
      if (e is! Map) continue;
      out.add(CommandInfo.fromJson(e.cast<String, dynamic>()));
    }
    for (final e in results[1]) {
      if (e is! Map) continue;
      final s = SkillInfo.fromJson(e.cast<String, dynamic>());
      out.add(CommandInfo(
        name: s.id,
        description: s.description ?? s.name,
        skill: true,
      ));
    }
    return out;
  }

  Future<List<AgentInfo>> listAgents({String? directory}) async {
    final r = await dio.get<dynamic>('/api/agent',
        queryParameters: _locationQuery(directory));
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => AgentInfo.fromJson(e.cast<String, dynamic>()))
        .where((a) => !a.hidden && a.mode == 'primary')
        .toList();
  }

  Future<List<ModelInfo>> listModels({String? directory}) async {
    final r = await dio.get<dynamic>('/api/model',
        queryParameters: _locationQuery(directory));
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => ModelInfo.fromJson(e.cast<String, dynamic>()))
        .where((m) =>
            m.enabled && m.status != 'deprecated' && m.status != 'disabled')
        .toList();
  }

  Future<void> switchAgent(String sessionId, String agent) async {
    await dio.post('/api/session/$sessionId/agent',
        data: {'agent': agent.toLowerCase()});
  }

  Future<void> switchModel(String sessionId, ModelRef model) async {
    final m = <String, dynamic>{
      'id': model.id,
      'providerID': model.providerID,
    };
    if (model.variant != null) {
      m['variant'] = model.variant;
    }
    await dio.post('/api/session/$sessionId/model', data: {'model': m});
  }

  Future<List<SessionMessage>> messages(String sessionId, {int? limit}) async {
    final r = await dio.get<dynamic>(
      '/api/session/$sessionId/message',
      queryParameters: {
        'order': 'asc',
        'limit': ?limit,
      },
    );
    return _messageListFrom(r.data);
  }

  Future<MessagesPage> messagesPage(String sessionId,
      {required int limit, String? cursor}) async {
    final params = <String, dynamic>{'limit': limit};
    if (cursor != null && cursor.isNotEmpty) {
      params['cursor'] = cursor;
    } else {
      params['order'] = 'desc';
    }
    final r = await dio.get<dynamic>(
      '/api/session/$sessionId/message',
      queryParameters: params,
    );
    final d = _asMap(r.data);
    final cur = (d['cursor'] as Map?) ?? const {};
    final entries = _messageListFrom(d['data']).reversed.toList();
    return MessagesPage(
      entries,
      cur['next']?.toString(),
      cur['previous']?.toString(),
    );
  }

  Future<MessagesPage> messagesPageCompute(String sessionId,
      {required int limit, String? cursor}) async {
    if (runtimeType != OpencodeClient) {
      return messagesPage(sessionId, limit: limit, cursor: cursor);
    }
    final params = <String, dynamic>{'limit': limit};
    if (cursor != null && cursor.isNotEmpty) {
      params['cursor'] = cursor;
    } else {
      params['order'] = 'desc';
    }
    final r = await dio.get<ResponseBody>(
      '/api/session/$sessionId/message',
      queryParameters: params,
      options: Options(responseType: ResponseType.stream),
    );
    final body = await _readBodyBounded(r, sessionId);
    if (body.isEmpty) {
      return MessagesPage(const [], null, null);
    }
    final parsed = await compute(decodeMessagePage, body);
    return MessagesPage(
      parsed.entries.reversed.toList(),
      parsed.olderCursor,
      parsed.newerCursor,
    );
  }

  Future<SessionMessage> message(String sessionId, String messageId) async {
    final r = await dio.get<dynamic>('/api/session/$sessionId/message/$messageId');
    return SessionMessage.fromJson(_dataMap(r.data));
  }

  Future<LatestMessageSummary> latestMessageSummary(String sessionId) async {
    final r = await dio.get<dynamic>(
      '/api/session/$sessionId/message',
      queryParameters: const {'order': 'desc', 'limit': 1},
    );
    final data = _asMap(r.data)['data'];
    if (data is! List || data.isEmpty) return const LatestMessageSummary();
    final first = data.first;
    if (first is! Map) return const LatestMessageSummary();
    final time = first['time'];
    int? latest;
    if (time is Map) {
      for (final key in const ['created', 'streamed', 'completed']) {
        final v = time[key];
        if (v is num && v.toInt() > 1e12) {
          final ms = v.toInt();
          if (latest == null || ms > latest) latest = ms;
        }
      }
    }
    return LatestMessageSummary(
        at: latest,
        message: SessionMessage.fromJson(first.cast<String, dynamic>()));
  }

  Future<List<Permission>> pendingPermissions(String directory) async {
    final r = await dio.get<dynamic>('/api/permission/request',
        queryParameters: _locationQuery(directory));
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => Permission.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<List<Permission>> sessionPermissions(String sessionId) async {
    final r = await dio.get<dynamic>('/api/session/$sessionId/permission');
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => Permission.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<void> respondPermission(
    String sessionId,
    String permissionId,
    String response,
  ) async {
    await dio.post(
      '/api/session/$sessionId/permission/$permissionId/reply',
      data: {'decision': response},
    );
  }

  Future<List<FormInfo>> listForms({String? directory}) async {
    final r = await dio.get<dynamic>('/api/form',
        queryParameters: _locationQuery(directory));
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => FormInfo.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<List<FormInfo>> sessionForms(String sessionId) async {
    final r = await dio.get<dynamic>('/api/session/$sessionId/form');
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) => FormInfo.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<void> replyForm(
    String sessionId,
    String formId,
    Map<String, dynamic> answer,
  ) async {
    await dio.post(
      '/api/session/$sessionId/form/$formId/reply',
      data: {'answer': answer},
    );
  }

  Future<void> cancelForm(String sessionId, String formId) async {
    await dio.delete<dynamic>('/api/session/$sessionId/form/$formId');
  }

  Future<Map<String, dynamic>> prompt(
    String sessionId, {
    required String text,
    List<Map<String, dynamic>> files = const [],
    List<Map<String, dynamic>> skills = const [],
    Duration? sendTimeout,
  }) async {
    final body = <String, dynamic>{'text': text};
    if (files.isNotEmpty) body['files'] = files;
    if (skills.isNotEmpty) body['skills'] = skills;
    final r = await dio.post(
      '/api/session/$sessionId/prompt',
      data: body,
      options: sendTimeout == null ? null : Options(sendTimeout: sendTimeout),
    );
    return _dataMap(r.data);
  }

  Future<void> shell(
    String sessionId, {
    required String command,
    Duration receiveTimeout = const Duration(minutes: 10),
  }) async {
    await dio.post(
      '/api/session/$sessionId/shell',
      data: {'command': command},
      options: Options(receiveTimeout: receiveTimeout),
    );
  }

  Future<void> command(
    String sessionId, {
    required String command,
    String arguments = '',
    List<Map<String, dynamic>> files = const [],
    Duration? sendTimeout,
  }) async {
    final body = <String, dynamic>{
      'name': command,
      'text': arguments,
    };
    if (files.isNotEmpty) body['files'] = files;
    await dio.post(
      '/api/session/$sessionId/command',
      data: body,
      options: sendTimeout == null ? null : Options(sendTimeout: sendTimeout),
    );
  }

  Future<void> interrupt(String sessionId) async {
    await dio.post('/api/session/$sessionId/interrupt');
  }

  Future<void> compact(String sessionId) async {
    await dio.post('/api/session/$sessionId/compact');
  }

  Future<void> revert(String sessionId, {required String messageID}) async {
    await dio.post(
      '/api/session/$sessionId/revert/stage',
      data: {'messageID': messageID},
    );
    await dio.post('/api/session/$sessionId/revert/commit');
  }

  Future<List<FileDiff>> diff(
    String sessionId, {
    String? directory,
    String? mode,
    String? messageID,
    String? base,
    int? context,
  }) async {
    final dir = directory != null && directory.isNotEmpty ? directory : null;
    if (messageID != null && messageID.isNotEmpty) {
      final params = <String, dynamic>{'from': messageID, 'context': context ?? kVcsDiffContext};
      final r = await dio.get<dynamic>(
        '/api/session/$sessionId/diff',
        queryParameters: params,
      );
      return _diffListFrom(r.data);
    }
    final params = <String, dynamic>{
      'mode': mode ?? 'working',
      'context': context ?? kVcsDiffContext,
      'untracked': 'files',
    };
    if (base != null && base.isNotEmpty) params['base'] = base;
    if (dir != null) params.addAll(_locationQuery(dir));
    final r = await dio.get<dynamic>('/api/vcs/diff', queryParameters: params);
    return _diffListFrom(r.data);
  }

  /// GET /api/vcs/base 的 review base 解析（design-branch-diff-fork-base §3.2）：
  /// 200 且 data 非空返回 ref（全名，如 refs/heads/iterate，可直接作为 diff 的
  /// base 透传）；503 / 异常 / data 为 null（spec 合法形状——全新目录 provider
  /// 未注册的秒级窗口）一律返回 null，调用方降级为不传 base。
  Future<VcsBaseInfo?> vcsBase({String? directory}) async {
    try {
      final r = await dio.get<dynamic>(
        '/api/vcs/base',
        queryParameters: _locationQuery(directory),
      );
      final data = _asMap(r.data)['data'];
      if (data is! Map) return null;
      final ref = data['ref']?.toString() ?? '';
      if (ref.isEmpty) return null;
      return VcsBaseInfo(
        name: data['name']?.toString() ?? '',
        ref: ref,
        source: data['source']?.toString() ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<FileNode>> listFiles({
    required String directory,
    required String path,
  }) async {
    final params = _locationQuery(directory);
    if (path.isNotEmpty && path != '.') params['path'] = path;
    final r = await dio.get<dynamic>('/api/fs/list', queryParameters: params);
    final base = _asMap(r.data)['location'];
    final baseDir = base is Map ? base['directory']?.toString() ?? directory : directory;
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) {
          final entry = e.cast<String, dynamic>();
          return FileNode.fromFsEntry(
            (entry['path'] ?? '').toString(),
            (entry['type'] ?? 'file').toString(),
            baseDirectory: baseDir,
          );
        })
        .toList();
  }

  Future<StreamedFile> readFileStream({
    required String directory,
    required String path,
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final raw = raw_download.rawDownloadDio(dio);
    try {
      final encoded = path
          .split('/')
          .map((s) => Uri.encodeComponent(s))
          .join('/');
      final r = await raw.get<dynamic>(
        '/api/fs/read/$encoded',
        queryParameters: _locationQuery(directory),
        options: Options(responseType: ResponseType.bytes),
        onReceiveProgress: onProgress,
        cancelToken: cancelToken,
      );
      final body = raw_download.decodeDownloadBody(
        r.data as Uint8List,
        r.headers.value('content-encoding'),
      );
      final mime = r.headers.value('content-type')?.split(';').first.trim();
      if (body.length < kInlineParseLimit) {
        return parseStreamedFile((body, mime));
      }
      return await compute(parseStreamedFile, (body, mime));
    } finally {
      raw.close(force: true);
    }
  }

  Future<FileDownloadResult> downloadFile({
    required String directory,
    required String path,
    void Function(int resumedFrom, int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) {
    return fileDownloader.download(
      dio: dio,
      directory: directory,
      path: path,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
  }

  Future<List<FileNode>> findFiles({
    required String directory,
    required String path,
    required String query,
  }) async {
    final base = directory.endsWith('/')
        ? directory.substring(0, directory.length - 1)
        : directory;
    final searchRoot = path.isEmpty
        ? base
        : base.isEmpty
            ? path
            : '$base/$path';
    final r = await dio.get<dynamic>('/api/fs/find', queryParameters: {
      ..._locationQuery(searchRoot),
      'query': query,
    });
    String toRel(String s) => path.isEmpty ? s : '$path/$s';
    return _dataList(r.data)
        .whereType<Map>()
        .map((e) {
          final entry = e.cast<String, dynamic>();
          final p = (entry['path'] ?? '').toString();
          return FileNode.fromFsEntry(
            toRel(p),
            (entry['type'] ?? 'file').toString(),
          );
        })
        .toList();
  }

  List<FileDiff> _diffListFrom(dynamic data) {
    final list = data is Map ? data['data'] : data;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => FileDiff.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  List<SessionMessage> _messageListFrom(dynamic data) {
    final list = data is Map ? data['data'] : data;
    if (list is! List) return const [];
    return list
        .whereType<Map>()
        .map((e) => SessionMessage.fromJson(e.cast<String, dynamic>()))
        .toList(growable: false);
  }

  Map<String, dynamic> _dataMap(dynamic data) {
    final outer = _asMap(data);
    final inner = outer['data'];
    if (inner is Map) return inner.cast<String, dynamic>();
    return outer;
  }

  List<dynamic> _dataList(dynamic data) {
    final list = data is Map ? data['data'] : data;
    return list is List ? list : const [];
  }

  Future<List<dynamic>> _try(Future<List<dynamic>> Function() f) async {
    try {
      return await f();
    } catch (_) {
      return const [];
    }
  }

  static Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return data.cast<String, dynamic>();
    if (data is String && data.trim().isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    }
    return const {};
  }
}

const int kInlineParseLimit = 500 * 1024;

@visibleForTesting
class DecodedMessagePage {
  final List<SessionMessage> entries;
  final String? olderCursor;
  final String? newerCursor;
  const DecodedMessagePage(this.entries, this.olderCursor, this.newerCursor);
}

@visibleForTesting
DecodedMessagePage decodeMessagePage(String body) {
  final d = jsonDecode(body);
  if (d is! Map) return const DecodedMessagePage([], null, null);
  final list = d['data'];
  final cur = (d['cursor'] as Map?) ?? const {};
  final entries = list is List
      ? list
          .whereType<Map>()
          .map((e) => SessionMessage.fromJson(e.cast<String, dynamic>()))
          .toList(growable: false)
      : const <SessionMessage>[];
  return DecodedMessagePage(
    entries,
    cur['next']?.toString(),
    cur['previous']?.toString(),
  );
}

const int kMaxMessagePageBytes = 8 << 20;

Future<String> _readBodyBounded(
    Response<ResponseBody> r, String sessionId) async {
  final data = r.data;
  if (data == null) return '';
  final headerVals = data.headers[Headers.contentLengthHeader];
  final declared =
      headerVals == null || headerVals.isEmpty ? null : int.tryParse(headerVals.first);
  if (declared != null && declared > kMaxMessagePageBytes) {
    throw MessagePageTooLargeException(
        size: declared, limit: kMaxMessagePageBytes, sessionId: sessionId);
  }
  final chunks = <List<int>>[];
  var total = 0;
  await for (final chunk in data.stream) {
    total += chunk.length;
    if (total > kMaxMessagePageBytes) {
      throw MessagePageTooLargeException(
          size: total, limit: kMaxMessagePageBytes, sessionId: sessionId);
    }
    chunks.add(chunk);
  }
  if (total == 0) return '';
  final bytes = Uint8List(total);
  var offset = 0;
  for (final c in chunks) {
    bytes.setAll(offset, c);
    offset += c.length;
  }
  return utf8.decode(bytes, allowMalformed: true);
}

const int kVcsDiffContext = 3;

StreamedFile parseStreamedFile((Uint8List, String?) args) {
  final body = args.$1;
  final mime = args.$2;
  final type = isTextMime(mime) ? 'text' : 'binary';
  if (type == 'text') {
    return StreamedFile(
      type: type,
      mimeType: mime,
      text: utf8.decode(body, allowMalformed: true),
    );
  }
  return StreamedFile(
    type: type,
    mimeType: mime,
    bytes: body,
  );
}

bool isTextMime(String? mime) {
  if (mime == null || mime.isEmpty) return true;
  final m = mime.toLowerCase();
  if (m.startsWith('text/')) return true;
  if (m == 'application/json') return true;
  if (m == 'application/jsonl') return true;
  if (m == 'application/json5') return true;
  if (m == 'application/xml') return true;
  if (m == 'application/yaml' || m == 'application/x-yaml' || m == 'text/yaml') {
    return true;
  }
  if (m == 'application/javascript' || m == 'text/javascript') return true;
  if (m == 'application/x-empty') return true;
  return false;
}
