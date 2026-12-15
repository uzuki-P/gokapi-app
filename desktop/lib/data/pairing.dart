import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';

class RelayRoute {
  const RelayRoute({
    required this.url,
    required this.id,
    required this.secret,
  });

  final String url;
  final String id;
  final String secret;

  Map<String, dynamic> toJson() => {
        'url': url,
        'id': id,
        'secret': secret,
      };

  static RelayRoute? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final url = (raw['url'] ?? '').toString().trim();
    final id = (raw['id'] ?? '').toString().trim();
    final secret = (raw['secret'] ?? '').toString().trim();
    if (url.isEmpty || id.isEmpty || secret.isEmpty) return null;
    return RelayRoute(url: url, id: id, secret: secret);
  }

  @override
  String toString() => 'RelayRoute($url)';
}

class ServerCredentials {
  const ServerCredentials({
    required this.serverUrl,
    required this.apiKey,
    this.relay,
  });

  final String serverUrl;
  final String apiKey;
  final RelayRoute? relay;

  Map<String, dynamic> toJson() => {
        'serverUrl': serverUrl,
        'apiKey': apiKey,
        if (relay != null) 'relay': relay!.toJson(),
      };

  static ServerCredentials? fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final serverUrl = (raw['serverUrl'] ?? '').toString().trim();
    final apiKey = (raw['apiKey'] ?? '').toString().trim();
    if (serverUrl.isEmpty || apiKey.isEmpty) return null;
    return ServerCredentials(
      serverUrl: serverUrl,
      apiKey: apiKey,
      relay: RelayRoute.fromJson(raw['relay']),
    );
  }

  @override
  String toString() => 'ServerCredentials($serverUrl)';
}

class PairingLink {
  const PairingLink({
    required this.device,
    required this.credentials,
  });

  final String device;
  final ServerCredentials credentials;
}

String normalizeServerUrl(String input) {
  final raw = input.trim();
  if (raw.isEmpty) {
    throw const GokapiException('Enter a valid HTTPS server URL.');
  }
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.scheme.isEmpty || uri.host.isEmpty) {
    throw const GokapiException('Enter a valid HTTPS server URL.');
  }
  if (uri.scheme.toLowerCase() != 'https') {
    throw const GokapiException('Use HTTPS to protect your API key.');
  }
  if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
    throw const GokapiException(
      'Enter the server URL without a login, query, or fragment.',
    );
  }
  return uri.toString().replaceFirst(RegExp(r'/+$'), '');
}

String thumbsUrl(String serverUrl) {
  final uri = Uri.tryParse(serverUrl);
  if (uri == null || uri.host.isEmpty) return '';
  final host = uri.host;
  if (!host.contains('.') || InternetAddress.tryParse(host) != null) {
    return '';
  }
  final dot = host.indexOf('.');
  final newHost = '${host.substring(0, dot)}-thumbs${host.substring(dot)}';
  final rebuilt = Uri(
    scheme: uri.scheme,
    host: newHost,
    port: uri.hasPort ? uri.port : null,
  );
  return rebuilt.toString().replaceFirst(RegExp(r'/+$'), '');
}

PairingLink parsePairingLink(String text) {
  const invalid =
      "That isn't a Gokapi pairing link. Pair this device again to get a new one.";
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.path != '/pair' ||
      uri.fragment.trim().isEmpty) {
    throw const GokapiException(invalid);
  }
  final frag = uri.fragment.trim();
  Uint8List decoded;
  try {
    decoded = base64Url.decode(base64Url.normalize(frag));
  } catch (_) {
    throw const GokapiException(invalid);
  }
  Map<String, dynamic> payload;
  try {
    final jsonVal = jsonDecode(utf8.decode(decoded));
    if (jsonVal is! Map<String, dynamic>) {
      throw const GokapiException(invalid);
    }
    payload = jsonVal;
  } catch (_) {
    throw const GokapiException(invalid);
  }
  if (payload['v'] != 1) {
    throw const GokapiException(
      'This pairing link needs a newer version of the app.',
    );
  }
  String serverUrl;
  String relayUrl;
  try {
    serverUrl = normalizeServerUrl((payload['url'] ?? '').toString());
    relayUrl = normalizeServerUrl((payload['relay'] ?? '').toString());
  } catch (_) {
    throw const GokapiException(invalid);
  }
  final parsedServer = Uri.tryParse(serverUrl);
  if (parsedServer == null ||
      parsedServer.host.toLowerCase() != uri.host.toLowerCase()) {
    throw const GokapiException(
      "The pairing link's server doesn't match the link's host.",
    );
  }
  final key = (payload['key'] ?? '').toString().trim();
  final relayId = (payload['relayId'] ?? '').toString().trim();
  final relaySecret = (payload['relaySecret'] ?? '').toString().trim();
  for (final s in [key, relayId, relaySecret]) {
    if (s.isEmpty || !_isPrintableNonSpaceAscii(s)) {
      throw const GokapiException(invalid);
    }
  }
  final rawDevice = (payload['name'] ?? '').toString().trim();
  final device = rawDevice.isEmpty ? 'this device' : rawDevice;
  return PairingLink(
    device: device,
    credentials: ServerCredentials(
      serverUrl: serverUrl,
      apiKey: key,
      relay: RelayRoute(url: relayUrl, id: relayId, secret: relaySecret),
    ),
  );
}

bool _isPrintableNonSpaceAscii(String s) {
  for (final code in s.codeUnits) {
    if (code < 33 || code > 126) return false;
  }
  return true;
}

String hostOf(String serverUrl) {
  final uri = Uri.tryParse(serverUrl);
  if (uri == null || uri.host.isEmpty) return '';
  return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
}

void validatePassword(String password) {
  for (final code in password.codeUnits) {
    if (code < 32 || code > 126) {
      throw const GokapiException(
        'Use printable ASCII characters for the file password.',
      );
    }
  }
}
