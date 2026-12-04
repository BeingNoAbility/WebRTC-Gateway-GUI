class IssuedShareRecord {
  final String id;
  final String profileId;
  final String nodeId;
  final String url;
  final String note;
  final String pathScope;
  final bool readOnly;
  final int? maxConnections;
  final DateTime createdAt;
  final DateTime expiresAt;
  final bool revoked;

  const IssuedShareRecord({
    required this.id,
    required this.profileId,
    required this.nodeId,
    required this.url,
    this.note = '',
    this.pathScope = '',
    this.readOnly = false,
    this.maxConnections,
    required this.createdAt,
    required this.expiresAt,
    this.revoked = false,
  });

  bool get isExpired => DateTime.now().isAfter(expiresAt);
  bool get isActive => !revoked && !isExpired;

  IssuedShareRecord copyWith({bool? revoked, String? note}) =>
      IssuedShareRecord(
        id: id,
        profileId: profileId,
        nodeId: nodeId,
        url: url,
        note: note ?? this.note,
        pathScope: pathScope,
        readOnly: readOnly,
        maxConnections: maxConnections,
        createdAt: createdAt,
        expiresAt: expiresAt,
        revoked: revoked ?? this.revoked,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'profile_id': profileId,
    'node_id': nodeId,
    'url': url,
    'note': note,
    'path_scope': pathScope,
    'read_only': readOnly,
    if (maxConnections != null) 'max_connections': maxConnections,
    'created_at': createdAt.toUtc().toIso8601String(),
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'revoked': revoked,
  };

  factory IssuedShareRecord.fromJson(Map<String, dynamic> json) {
    final created =
        DateTime.tryParse(json['created_at'] as String? ?? '') ??
        DateTime.now().toUtc();
    final expires =
        DateTime.tryParse(json['expires_at'] as String? ?? '') ?? created;
    return IssuedShareRecord(
      id: json['id'] as String? ?? '',
      profileId: json['profile_id'] as String? ?? '',
      nodeId: json['node_id'] as String? ?? '',
      url: json['url'] as String? ?? '',
      note: json['note'] as String? ?? '',
      pathScope: json['path_scope'] as String? ?? '',
      readOnly: json['read_only'] as bool? ?? false,
      maxConnections: (json['max_connections'] as num?)?.toInt(),
      createdAt: created,
      expiresAt: expires,
      revoked: json['revoked'] as bool? ?? false,
    );
  }
}
