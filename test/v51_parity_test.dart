import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:webrtc_gateway_gui/core/format_utils.dart';
import 'package:webrtc_gateway_gui/core/i18n.dart';
import 'package:webrtc_gateway_gui/core/log_line_parser.dart';
import 'package:webrtc_gateway_gui/core/proxy_templates.dart';
import 'package:webrtc_gateway_gui/core/validators.dart';
import 'package:webrtc_gateway_gui/models/agent_profile.dart';
import 'package:webrtc_gateway_gui/services/config_repository.dart';
import 'package:webrtc_gateway_gui/services/process_supervisor.dart';
import 'package:yaml/yaml.dart';

void main() {
  tearDown(() => AppI18n().setLocale('zh'));

  group('Upstream v5.1.1 Golden Vectors, Slog Parser, YAML Parity & Proxy Tests', () {
    test(
      'GatewayValidators matches all 8 categories of upstream config_validation_vectors.json',
      () {
        final raw = File(p.join('test', 'fixtures', 'config_validation_vectors.json'))
            .readAsStringSync();
        final vectors = jsonDecode(raw) as Map<String, dynamic>;

        List<String> list(String section, String key) =>
            ((vectors[section] as Map<String, dynamic>)[key] as List<dynamic>).cast<String>();

        for (final v in list('node_id', 'valid')) {
          expect(GatewayValidators.validateNodeId(v), isNull, reason: 'valid node_id: $v');
        }
        for (final v in list('node_id', 'invalid')) {
          expect(GatewayValidators.validateNodeId(v), isNotNull, reason: 'invalid node_id: $v');
        }

        for (final v in list('portal_url', 'valid')) {
          expect(GatewayValidators.validatePortalUrl(v), isNull, reason: 'valid portal_url: $v');
        }
        for (final v in list('portal_url', 'invalid')) {
          expect(
            GatewayValidators.validatePortalUrl(v),
            isNotNull,
            reason: 'invalid portal_url: $v',
          );
        }

        for (final v in list('secret', 'bearer_valid')) {
          expect(
            GatewayValidators.validateSecretHygiene(
              v,
              fieldLabelZh: '密钥',
              fieldLabelEn: 'Secret',
              required: true,
              minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
            ),
            isNull,
            reason: 'valid bearer secret: $v',
          );
        }
        for (final v in list('secret', 'bearer_invalid')) {
          expect(
            GatewayValidators.validateSecretHygiene(
              v,
              fieldLabelZh: '密钥',
              fieldLabelEn: 'Secret',
              required: true,
              minUtf8Bytes: GatewayValidators.minSignalSecretBytes,
            ),
            isNotNull,
            reason: 'invalid bearer secret: $v',
          );
        }
        for (final v in list('secret', 'access_valid')) {
          expect(
            GatewayValidators.validateSecretHygiene(
              v,
              fieldLabelZh: '密码',
              fieldLabelEn: 'Password',
              required: true,
            ),
            isNull,
            reason: 'valid access secret: $v',
          );
        }
        for (final v in list('secret', 'access_invalid')) {
          expect(
            GatewayValidators.validateSecretHygiene(
              v,
              fieldLabelZh: '密码',
              fieldLabelEn: 'Password',
              required: true,
            ),
            isNotNull,
            reason: 'invalid access secret: $v',
          );
        }

        for (final v in list('stun_url', 'valid')) {
          expect(GatewayValidators.validateStunServers(v), isNull, reason: 'valid stun_url: $v');
        }
        for (final v in list('stun_url', 'invalid')) {
          expect(
            GatewayValidators.validateStunServers(v),
            isNotNull,
            reason: 'invalid stun_url: $v',
          );
        }

        for (final v in list('turn_url', 'valid')) {
          expect(GatewayValidators.validateTurnUrl(v), isNull, reason: 'valid turn_url: $v');
        }
        for (final v in list('turn_url', 'invalid')) {
          expect(GatewayValidators.validateTurnUrl(v), isNotNull, reason: 'invalid turn_url: $v');
        }

        for (final v in list('proxy_url', 'valid')) {
          expect(GatewayValidators.validateProxyUrl(v), isNull, reason: 'valid proxy_url: $v');
        }
        for (final v in list('proxy_url', 'invalid')) {
          expect(GatewayValidators.validateProxyUrl(v), isNotNull, reason: 'invalid proxy_url: $v');
        }

        for (final v in list('upstream_host', 'valid')) {
          expect(
            GatewayValidators.validateHostPort(v, fieldLabelZh: 'Host', fieldLabelEn: 'Host'),
            isNull,
            reason: 'valid upstream_host: $v',
          );
        }
        for (final v in list('upstream_host', 'invalid')) {
          expect(
            GatewayValidators.validateHostPort(v, fieldLabelZh: 'Host', fieldLabelEn: 'Host'),
            isNotNull,
            reason: 'invalid upstream_host: $v',
          );
        }

        for (final v in list('cap_path', 'valid')) {
          expect(GatewayValidators.validateCapPathPrefix(v), isNull, reason: 'valid cap_path: $v');
        }
        for (final v in list('cap_path', 'invalid')) {
          expect(
            GatewayValidators.validateCapPathPrefix(v),
            isNotNull,
            reason: 'invalid cap_path: $v',
          );
        }
      },
    );

    test('GatewayValidators catches Dart Uri.tryParse traps, STUN, percent-decoded cap paths, and file dir paths', () {
      // Raw authority slicing traps (Dart Uri.tryParse silently drops :0 on socks5 / trailing :)
      expect(GatewayValidators.validateProxyUrl('socks5://host:0'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('socks5h://host:0'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://host:0'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://host:'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://bad host:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://bad;host:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('socks5://user:pass@127.0.0.1:1080'), isNull);
      expect(GatewayValidators.validateProxyUrl('socks5://[::1]:1080'), isNull);

      expect(GatewayValidators.validatePortalUrl('https://host:/'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://host:'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://@host'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://bad host.example.com'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://bad;host.example.com'), isNotNull);
      expect(GatewayValidators.validatePortalUrl('https://[::1]:8443/'), isNull);
      expect(GatewayValidators.validatePortalUrl('https://[::1]:0/'), isNotNull);

      // RFC 7064 STUN server list
      expect(GatewayValidators.validateStunServers(''), isNull);
      expect(GatewayValidators.validateStunServers('none'), isNull);
      expect(GatewayValidators.validateStunServers('OFF'), isNull);
      expect(
        GatewayValidators.validateStunServers(
          'stun:stun.cloudflare.com:3478,stuns:[2001:db8::1]:5349',
        ),
        isNull,
      );
      expect(GatewayValidators.validateStunServers(', ,'), isNotNull);
      expect(
        GatewayValidators.validateStunServers('none,stun:stun.cloudflare.com:3478'),
        isNotNull,
      );
      expect(GatewayValidators.validateStunServers('stun://stun.cloudflare.com:3478'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:.bad.example:3478'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:bad.example:03478'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:bad.example:0'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:bad.example:70000'), isNotNull);
      expect(GatewayValidators.validateStunServers('stun:stun.cloudflare.com:3478\r\n'), isNotNull);

      // decodeKnownPercentHex cap path parity
      expect(GatewayValidators.validateCapPathPrefix('/file%2etxt'), isNull);
      expect(GatewayValidators.validateCapPathPrefix('/100%'), isNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%2e%2e/b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%2e%2e%3bfoo/b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%2fb'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%5cb'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%3fb'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%23b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%0ab'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a%00b'), isNotNull);

      // Trailing path separator check
      expect(
        GatewayValidators.validateFilePathNotDir(
          '/var/lib/agent/id.pem',
          fieldLabelZh: '路径',
          fieldLabelEn: 'Path',
        ),
        isNull,
      );
      expect(
        GatewayValidators.validateFilePathNotDir(
          '/var/lib/agent/',
          fieldLabelZh: '路径',
          fieldLabelEn: 'Path',
        ),
        isNotNull,
      );
      expect(
        GatewayValidators.validateFilePathNotDir(
          r'C:\agent\',
          fieldLabelZh: '路径',
          fieldLabelEn: 'Path',
        ),
        isNotNull,
      );
    });

    test('LogLineParser accurately handles slog text/JSON, escaped quotes, tags, pk_hash, and hints', () {
      // Escaped quotes & Windows path in slog text
      const slogEscaped =
          r'time=2026-12-19T12:00:00Z level=ERROR msg="Invalid node ID \"bad_id\" at C:\\Users\\dir\\" component=agent';
      expect(LogLineParser.detectLevel(slogEscaped), ParsedLogLevel.error);
      final parsed = LogLineParser.parseSlogFields(slogEscaped);
      expect(parsed['msg'], r'Invalid node ID "bad_id" at C:\Users\dir\');
      expect(parsed['component'], 'agent');

      // INFO line with error-like field names must stay INFO
      const slogInfo =
          '[nas] time=2026-12-19T12:00:00Z level=INFO msg="Session stats" upstream_errors=0 failed=0';
      expect(LogLineParser.detectLevel(slogInfo), ParsedLogLevel.info);

      // JSON raw & tag-prefixed
      const jsonErr =
          '{"time":"2026-12-19T12:00:00Z","level":"ERROR","msg":"Dial failed","err":"timeout"}';
      const taggedJsonWarn = '[SIGNAL] {"level":"WARN","msg":"Rate limit triggered"}';
      const taggedJsonDebug = '[nas] {"level":"DEBUG","msg":"ICE candidate"}';
      expect(LogLineParser.detectLevel(jsonErr), ParsedLogLevel.error);
      expect(LogLineParser.detectLevel(taggedJsonWarn), ParsedLogLevel.warn);
      expect(LogLineParser.detectLevel(taggedJsonDebug), ParsedLogLevel.debug);

      // Legacy bracket tags must never be stripped as source tags
      expect(LogLineParser.detectLevel('[ERR] connection closed'), ParsedLogLevel.error);
      expect(LogLineParser.detectLevel('[WRN] slow peer'), ParsedLogLevel.warn);
      expect(LogLineParser.detectLevel('[INF] ready'), ParsedLogLevel.info);
      expect(LogLineParser.detectLevel('[DBG] trace'), ParsedLogLevel.debug);

      // pk_hash extraction across v5.1 text, v5.1 JSON, v5.0.x legacy
      const hash = '1qfrCuKIGT80vTePo19iGg';
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          'time=2026-12-19T12:00:00Z level=INFO msg="Config check OK" identity=pk:$hash',
        ),
        hash,
      );
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          '{"level":"INFO","msg":"Config check OK","identity":"pk:$hash"}',
        ),
        hash,
      );
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          '[Agent] Config check OK | Node=nas Identity=pk:$hash',
        ),
        hash,
      );
      expect(
        LogLineParser.extractPkHashFromCheckLine(
          'level=INFO msg="Config check OK" identity=will-create(/tmp/id.pem)',
        ),
        isNull,
      );

      // Failure summary with Startup hint
      addTearDown(() => AppI18n().setLocale('zh'));
      AppI18n().setLocale('en');
      final summary = LogLineParser.extractFailureSummary([
        'time=2026-12-19T12:00:00Z level=INFO msg="Startup hint" component=agent hint="Use random 16+ byte secret."',
        'time=2026-12-19T12:00:00Z level=ERROR msg="SIGNAL_SECRET must be at least 16 bytes" component=agent',
      ]);
      expect(summary, 'SIGNAL_SECRET must be at least 16 bytes\nHint: Use random 16+ byte secret.');
      final jsonSummary = LogLineParser.extractFailureSummary([jsonErr]);
      expect(jsonSummary, 'Dial failed: timeout');
      AppI18n().setLocale('zh');
    });

    test('formatBytes and formatByteRate format edge values cleanly', () {
      expect(formatBytes(-5), '0 B');
      expect(formatBytes(0), '0 B');
      expect(formatBytes(842), '842 B');
      expect(formatBytes(12700), '12.4 KB');
      expect(formatBytes(1415578), '1.35 MB');
      expect(formatBytes(2254857830), '2.10 GB');

      expect(formatByteRate(double.nan), '0 B/s');
      expect(formatByteRate(double.infinity), '0 B/s');
      expect(formatByteRate(-1), '0 B/s');
      expect(formatByteRate(0), '0 B/s');
      expect(formatByteRate(512), '512 B/s');
      expect(formatByteRate(49152), '48 KB/s');
      expect(formatByteRate(2516582.4), '2.4 MB/s');
    });

    test('v5.1 YAML import/export handles log_level, log_format, ready_file ignore, and Fail-Closed rules', () async {
      final dir = Directory.systemTemp.createTempSync('webrtc_v51_yaml_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final repo = ConfigRepository(baseDirOverride: dir);
      await repo.init();

      // Agent YAML with ready_file + log_level + log_format
      final agentYaml = File(p.join(dir.path, 'agent_v51.yaml'));
      await agentYaml.writeAsString('''
node_id: "v51-node"
signal_url: "wss://signal.example.com/ws"
target_url: "https://127.0.0.1:8443"
ready_file: "/var/run/external.ready.json"
log_level: "WARN"
log_format: "JSON"
max_streams: 256
''');
      final agentSummary = await repo.importFromFile(agentYaml.path);
      expect(agentSummary['agents'], 1);
      expect(agentSummary['ignored_ready_file'], isTrue);
      final importedAgent = repo.profiles.firstWhere((p) => p.nodeId == 'v51-node');
      expect(importedAgent.logLevel, 'warn');
      expect(importedAgent.logFormat, 'json');
      final exportedAgent = loadYaml(importedAgent.toYamlString()) as YamlMap;
      expect(exportedAgent['log_level'], 'warn');
      expect(exportedAgent['log_format'], 'json');
      expect(exportedAgent.containsKey('ready_file'), isFalse);

      // Default log_level/log_format omitted from YAML
      final defaultYaml =
          loadYaml(AgentProfile(id: 'd', name: 'D', nodeId: 'd-node').toYamlString()) as YamlMap;
      expect(defaultYaml.containsKey('log_level'), isFalse);
      expect(defaultYaml.containsKey('log_format'), isFalse);

      // CLI args v5.1 vs -check vs v5.0.x
      final v51DaemonArgs = ProcessSupervisor.buildAgentArgs(
        importedAgent,
        metricsPort: 0,
        includeV51LogFlags: true,
        includeLogLevel: true,
        readyFile: '/tmp/r.json',
        exitOnStdinEof: true,
      );
      expect(v51DaemonArgs, containsAllInOrder(['-log-level', 'warn']));
      expect(v51DaemonArgs, containsAllInOrder(['-log-format', 'json']));
      expect(v51DaemonArgs, containsAllInOrder(['-ready-file', '/tmp/r.json']));
      expect(v51DaemonArgs, contains('-exit-on-stdin-eof'));

      final v51CheckArgs = ProcessSupervisor.buildAgentArgs(
        importedAgent,
        metricsPort: 0,
        includeV51LogFlags: true,
        includeLogLevel: false,
      );
      expect(v51CheckArgs, isNot(contains('-log-level')));
      expect(v51CheckArgs, containsAllInOrder(['-log-format', 'json']));
      expect(v51CheckArgs, isNot(contains('-ready-file')));
      expect(v51CheckArgs, isNot(contains('-exit-on-stdin-eof')));

      final v50Args = ProcessSupervisor.buildAgentArgs(importedAgent, metricsPort: 0);
      expect(v50Args, isNot(contains('-log-level')));
      expect(v50Args, isNot(contains('-log-format')));
      expect(v50Args, isNot(contains('-ready-file')));
      expect(v50Args, isNot(contains('-exit-on-stdin-eof')));

      // Signal YAML with ready_file + log_level + allow_anonymous_agents (must not inherit stale secret)
      repo.signalConfig.signalSecret = 'existing-stale-secret-1234';
      final sigYaml = File(p.join(dir.path, 'server_v51.yaml'));
      await sigYaml.writeAsString('''
addr: "127.0.0.1:8888"
dev: true
allow_anonymous_agents: true
ready_file: "/tmp/ignored.ready.json"
log_level: "debug"
log_format: "json"
''');
      final sigSummary = await repo.importFromFile(sigYaml.path);
      expect(sigSummary['signal'], isTrue);
      expect(sigSummary['ignored_ready_file'], isTrue);
      expect(repo.signalConfig.logLevel, 'debug');
      expect(repo.signalConfig.logFormat, 'json');
      expect(repo.signalConfig.allowAnonymousAgents, isTrue);
      expect(repo.signalConfig.signalSecret, isEmpty);

      // Fail-Closed invalid YAML rejections
      final badCases = <String, String>{
        'exit_on_stdin_eof': '''
node_id: "bad1"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
exit_on_stdin_eof: true
''',
        'max_streams_zero': '''
node_id: "bad2"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
max_streams: 0
''',
        'bad_log_level': '''
node_id: "bad3"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
log_level: "trace"
''',
        'bad_log_format': '''
node_id: "bad4"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
log_format: "xml"
''',
        'http_with_sni': '''
node_id: "bad5"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
sni: "app.example.com"
''',
        'http_with_insecure': '''
node_id: "bad6"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
insecure_target: true
''',
        'short_agent_secret': '''
node_id: "bad7"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
signal_secret: "too-short"
''',
        'signal_max_ip_conns_zero': '''
addr: "127.0.0.1:8888"
max_ip_conns: 0
''',
        'signal_max_ip_msgs_zero': '''
addr: "127.0.0.1:8888"
max_ip_msgs: 0
''',
        'signal_anon_plus_secret': '''
addr: "127.0.0.1:8888"
allow_anonymous_agents: true
signal_secret: "0123456789abcdef"
''',
        'dir_with_sni': '''
node_id: "bad8"
signal_url: "wss://signal.example.com/ws"
dir_path: "/tmp/public"
sni: "app.example.com"
''',
        'file_with_proxy': '''
node_id: "bad9"
signal_url: "wss://signal.example.com/ws"
file_path: "/tmp/demo.txt"
proxy_url: "http://127.0.0.1:8080"
''',
        'dir_with_upstream_host': '''
node_id: "bad10"
signal_url: "wss://signal.example.com/ws"
dir_path: "/tmp/public"
upstream_host: "app.example.com"
''',
        'agent_invalid_stun_yaml': '''
node_id: "bad11"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
stun_servers: "http://not-stun:3478"
''',
        'agent_non_string_sni': '''
node_id: "bad12"
signal_url: "wss://signal.example.com/ws"
target_url: "http://127.0.0.1:8080"
sni: 12345
''',
        'signal_non_string_node_secrets': '''
addr: "127.0.0.1:8888"
allow_anonymous_agents: true
node_secrets_file: 12345
''',
      };
      for (final entry in badCases.entries) {
        final f = File(p.join(dir.path, '${entry.key}.yaml'));
        await f.writeAsString(entry.value);
        await expectLater(
          repo.importFromFile(f.path),
          throwsFormatException,
          reason: 'Should fail closed on ${entry.key}',
        );
      }
    });

    test('GatewayValidators rejects percent-encoded URL hosts, proxy userinfo spaces, and handles edge cases', () {
      // Percent-encoded characters in non-IPv6 portal/proxy hosts must be rejected (matches Go v5.1.x).
      for (final badPortal in [
        'https://portal.example.com%20',
        'https://portal.example.com%3b',
        'https://portal.example.com%2f',
        'https://portal.example.com%09',
        'https://[fe80::1%25eth0]:8443',
        'https://[fe80::1%eth0]:8443',
      ]) {
        expect(
          GatewayValidators.validatePortalUrl(badPortal),
          isNotNull,
          reason: 'portal should reject $badPortal',
        );
      }
      expect(GatewayValidators.validatePortalUrl('https://[::1]:8443'), isNull);

      // Proxy userinfo cannot contain literal whitespace, while percent-encoded userinfo is valid.
      expect(GatewayValidators.validateProxyUrl('http://user:pa ss@127.0.0.1:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://proxy.example.com%20:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://proxy%3b.example.com:8080'), isNotNull);
      expect(GatewayValidators.validateProxyUrl('http://user%20name:pass@127.0.0.1:8080'), isNull);
      expect(GatewayValidators.validateProxyUrl('socks5://[::1]:1080'), isNull);

      // Cap path uppercase percent escapes and double-encoded literal segment parity.
      expect(GatewayValidators.validateCapPathPrefix('/a/%2E%2E/b'), isNotNull);
      expect(GatewayValidators.validateCapPathPrefix('/a/%252e%252e/b'), isNull);

      // formatByteRate must never round into 1024 B/s, 1024 KB/s, 1024 MB/s, or 100.0 KB/s.
      expect(formatByteRate(1023.4), '1023 B/s');
      expect(formatByteRate(1023.6), '1.0 KB/s');
      expect(formatByteRate(99.96 * 1024), '100 KB/s');
      expect(formatByteRate(1024 * 1024 - 10), '1.0 MB/s');
      expect(formatByteRate(1024 * 1024 * 1024 - 10000), '1.0 GB/s');

      // Truncated (>4096B) slog JSON line with ERROR inside msg must still classify as INFO.
      const truncatedJson =
          '[homeserver] {"time":"2026-12-19T12:00:00Z","level":"INFO","msg":"Previous ERROR recovered and very long payload without closing brace';
      expect(LogLineParser.detectLevel(truncatedJson), ParsedLogLevel.info);

      // Non-string node_id in fromUpstreamMap throws FormatException (not TypeError).
      expect(
        () => AgentProfile.fromUpstreamMap({
          'node_id': 123,
          'signal_url': 'ws://127.0.0.1:8888/ws',
          'target_url': 'http://127.0.0.1:8080',
        }),
        throwsFormatException,
      );
    });

    test(
      'ReverseProxyTemplates.buildNginx splits non-443 portal + 443 sandbox and aligns cert paths',
      () {
        final splitSameCert = ReverseProxyTemplates.buildNginx(
          portalOrigin: 'https://portal.example.com:8443',
          sandboxOrigin: 'https://*.sbx.example.com',
          listenAddr: '127.0.0.1:8888',
          separateCerts: false,
        );
        expect('server {'.allMatches(splitSameCert).length, 2);
        expect(splitSameCert, contains('listen 8443 ssl;\n    http2 on;'));
        expect(splitSameCert, contains('listen 443 ssl;\n    http2 on;'));
        expect(
          '/etc/letsencrypt/live/portal.example.com/fullchain.pem'.allMatches(splitSameCert).length,
          2,
        );
        expect(splitSameCert, contains('proxy_set_header X-Forwarded-Proto \$scheme;'));
        expect(splitSameCert, contains('proxy_buffering off;'));
      },
    );
  });
}
