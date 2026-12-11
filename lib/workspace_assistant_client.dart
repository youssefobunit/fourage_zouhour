import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

sealed class WorkspaceAssistantEvent {
  const WorkspaceAssistantEvent();
}

class WorkspaceAssistantText extends WorkspaceAssistantEvent {
  const WorkspaceAssistantText(this.text);
  final String text;
}

class WorkspaceAssistantTool extends WorkspaceAssistantEvent {
  const WorkspaceAssistantTool(this.name, this.arguments);
  final String name;
  final Map<String, dynamic> arguments;
}

class WorkspaceAssistantClient {
  const WorkspaceAssistantClient(this._client);
  final SupabaseClient _client;

  Stream<WorkspaceAssistantEvent> ask(
    List<Map<String, String>> messages, {
    required Future<void> abortSignal,
  }) async* {
    final response = await _client.functions.invoke(
      'workspace-assistant',
      headers: const {'Accept': 'text/event-stream'},
      body: {'messages': messages},
      abortSignal: abortSignal,
    );
    final data = response.data;
    if (data is! Stream<List<int>>) {
      throw const FormatException('Expected an assistant stream.');
    }
    yield* decodeWorkspaceAssistant(data);
  }
}

Stream<WorkspaceAssistantEvent> decodeWorkspaceAssistant(
  Stream<List<int>> bytes,
) async* {
  final eventData = <String>[];
  final toolName = StringBuffer();
  final toolArguments = StringBuffer();
  var finished = false;

  await for (final line
      in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.startsWith('data:')) {
      eventData.add(line.substring(5).trimLeft());
      continue;
    }
    if (line.isNotEmpty || eventData.isEmpty) continue;
    final data = eventData.join('\n');
    eventData.clear();
    if (data == '[DONE]') {
      finished = true;
      break;
    }

    final event = jsonDecode(data);
    if (event is! Map || event['error'] != null) {
      throw const FormatException('Invalid assistant response.');
    }
    if (event['choices'] case [final Map choice, ...]) {
      finished = choice['finish_reason'] != null;
      if (choice['delta'] case final Map delta) {
        if (delta['content'] case final String text when text.isNotEmpty) {
          yield WorkspaceAssistantText(text);
        }
        if (delta['tool_calls'] case final List calls) {
          for (final call in calls) {
            if (call is! Map || call['index'] != 0) {
              throw const FormatException('Expected a single assistant tool.');
            }
            if (call['function'] case final Map function) {
              if (function['name'] case final String name) toolName.write(name);
              if (function['arguments'] case final String args) {
                toolArguments.write(args);
              }
            }
          }
        }
      }
    }
  }

  if (!finished) throw const FormatException('Incomplete assistant response.');
  if (toolName.isNotEmpty || toolArguments.isNotEmpty) {
    final args = jsonDecode(toolArguments.toString());
    if (toolName.isEmpty || args is! Map<String, dynamic>) {
      throw const FormatException('Invalid assistant tool arguments.');
    }
    yield WorkspaceAssistantTool(toolName.toString(), args);
  }
}
