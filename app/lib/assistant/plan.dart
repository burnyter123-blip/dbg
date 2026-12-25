import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

class PlanTokens {
  const PlanTokens({
    required this.access,
    required this.refresh,
    required this.expiresAt,
    this.client,
  });

  factory PlanTokens.fromJson(Map<String, Object?> json) => PlanTokens(
    access: json['access']! as String,
    refresh: json['refresh']! as String,
    expiresAt: DateTime.fromMillisecondsSinceEpoch(json['expires_at']! as int),
    client: json['client'] as String?,
  );

  factory PlanTokens.fromResponse(
    Map<String, Object?> json, {
    String? refresh,
    String? client,
  }) => PlanTokens(
    access: json['access_token']! as String,
    refresh: json['refresh_token'] as String? ?? refresh!,
    expiresAt: DateTime.now().add(
      Duration(seconds: (json['expires_in'] as num?)?.toInt() ?? 3600),
    ),
    client: client,
  );

  final String access;
  final String refresh;
  final DateTime expiresAt;

  final String? client;

  bool get isFresh =>
      expiresAt.isAfter(DateTime.now().add(const Duration(minutes: 1)));

  String toJson() => jsonEncode({
    'access': access,
    'refresh': refresh,
    'expires_at': expiresAt.millisecondsSinceEpoch,
    'client': ?client,
  });
}

abstract interface class SignIn {
  Uri get url;

  Future<String> get arrival;

  Future<PlanTokens> complete(String answer);
  Future<void> close();
}

abstract interface class PlanLogin {
  Future<SignIn> start();
  Future<PlanTokens> refresh(PlanTokens tokens);

  Future<void> revoke(PlanTokens tokens);
}

final _random = Random.secure();

String randomWord([int bytes = 32]) => base64Url
    .encode(List.generate(bytes, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

String challengeOf(String verifier) => base64Url
    .encode(sha256.convert(ascii.encode(verifier)).bytes)
    .replaceAll('=', '');

String randomUuid() {
  final bytes = List.generate(16, (_) => _random.nextInt(256));
  bytes[6] = bytes[6] & 0x0f | 0x40;
  bytes[8] = bytes[8] & 0x3f | 0x80;
  final hex = [
    for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  return [
    hex.substring(0, 8),
    hex.substring(8, 12),
    hex.substring(12, 16),
    hex.substring(16, 20),
    hex.substring(20),
  ].join('-');
}
