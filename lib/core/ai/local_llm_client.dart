import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// Configuration for a user-supplied (BYOK) local/LAN OpenAI-compatible LLM
/// server such as Ollama, LM Studio, or vLLM.
class LocalLlmConfig {
  const LocalLlmConfig({
    this.baseUrl = 'http://192.168.1.100:11434/v1',
    this.modelName = 'qwen2.5-vl:7b',
    this.apiKey = '',
  });

  final String baseUrl;
  final String modelName;
  final String apiKey;

  LocalLlmConfig copyWith({
    String? baseUrl,
    String? modelName,
    String? apiKey,
  }) {
    return LocalLlmConfig(
      baseUrl: baseUrl ?? this.baseUrl,
      modelName: modelName ?? this.modelName,
      apiKey: apiKey ?? this.apiKey,
    );
  }
}

/// Structured auto-tagging result produced by a local multimodal model.
class AiTagResult {
  const AiTagResult({
    required this.summary,
    required this.tags,
  });

  final String summary;
  final List<String> tags;
}

/// Privacy-first OpenAI-compatible HTTP client for LAN-local LLM servers.
///
/// Batch operations enforce a configurable [batchDelay] (default 1 second)
/// between consecutive requests to avoid overloading local Ollama/vLLM engines.
class LocalLlmClient {
  LocalLlmClient({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  final http.Client _http;

  String _normalizedBase(String baseUrl) {
    final trimmed = baseUrl.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  Map<String, String> _headers(String apiKey) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (apiKey.trim().isNotEmpty) {
      headers['Authorization'] = 'Bearer ${apiKey.trim()}';
    }
    return headers;
  }

  /// Tests connectivity by querying `GET <baseUrl>/models`.
  Future<(bool ok, String message)> testConnection(LocalLlmConfig config) async {
    try {
      final uri = Uri.parse('${_normalizedBase(config.baseUrl)}/models');
      final response = await _http
          .get(uri, headers: _headers(config.apiKey))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return (true, '连接成功 (HTTP ${response.statusCode})');
      }
      return (false, '服务返回异常状态码: HTTP ${response.statusCode}');
    } catch (e) {
      return (false, '连接失败: $e');
    }
  }

  /// Sends one or more extracted JPEG keyframes to a local multimodal model
  /// and parses structured `{summary, tags}` JSON output.
  Future<AiTagResult> tagVideoKeyframes({
    required LocalLlmConfig config,
    required String title,
    required List<Uint8List> jpegFrames,
  }) async {
    final uri = Uri.parse('${_normalizedBase(config.baseUrl)}/chat/completions');
    final contentParts = <Map<String, dynamic>>[
      {
        'type': 'text',
        'text':
            '请根据视频标题“$title”和抽帧画面，输出严格 JSON 格式：{"summary":"一句话中文简介","tags":["标签1","标签2","标签3"]}，不要输出多余说明。',
      },
      for (final frame in jpegFrames)
        {
          'type': 'image_url',
          'image_url': {
            'url': 'data:image/jpeg;base64,${base64Encode(frame)}',
          },
        },
    ];

    final response = await _http
        .post(
          uri,
          headers: _headers(config.apiKey),
          body: jsonEncode({
            'model': config.modelName,
            'temperature': 0.2,
            'messages': [
              {'role': 'user', 'content': contentParts},
            ],
          }),
        )
        .timeout(const Duration(seconds: 60));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException(
        'Local LLM error HTTP ${response.statusCode}: ${response.body}',
        uri,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = decoded['choices'] as List<dynamic>? ?? const [];
    final rawText = choices.isNotEmpty
        ? ((choices.first as Map<String, dynamic>)['message']
                as Map<String, dynamic>)['content']
            .toString()
        : '';

    return _parseTagResponse(rawText);
  }

  /// Runs batch tagging sequentially with a mandatory [batchDelay] between
  /// calls to protect local inference servers from overload.
  Future<Map<String, AiTagResult>> batchTag({
    required LocalLlmConfig config,
    required List<({String itemId, String title, List<Uint8List> frames})> jobs,
    Duration batchDelay = const Duration(seconds: 1),
  }) async {
    final results = <String, AiTagResult>{};
    for (var i = 0; i < jobs.length; i++) {
      final job = jobs[i];
      results[job.itemId] = await tagVideoKeyframes(
        config: config,
        title: job.title,
        jpegFrames: job.frames,
      );
      if (i + 1 < jobs.length) {
        await Future<void>.delayed(batchDelay);
      }
    }
    return results;
  }

  AiTagResult _parseTagResponse(String raw) {
    final start = raw.indexOf('{');
    final end = raw.lastIndexOf('}');
    if (start != -1 && end > start) {
      try {
        final obj = jsonDecode(raw.substring(start, end + 1)) as Map<String, dynamic>;
        final summary = (obj['summary'] ?? '').toString().trim();
        final rawTags = obj['tags'];
        final tags = rawTags is List
            ? rawTags
                .map((e) => e.toString().trim())
                .where((e) => e.isNotEmpty)
                .toList(growable: false)
            : const <String>[];
        return AiTagResult(summary: summary, tags: tags);
      } catch (_) {}
    }
    return AiTagResult(summary: raw.trim(), tags: const []);
  }
}
