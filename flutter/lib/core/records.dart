// INFO: the same shapes as the PWA (app/js/app.js, sync format v:1), so a later sync can exchange them unchanged:
//       feed  { kind: 'feed', id: feedId(url), data: { url, title, since, added, g?, d? }, updatedAt }
//       item  { kind: 'item', id: entry id, data: { s, t?, u?, f?, p?, i? }, updatedAt }
//       Unknown fields from newer clients are kept as they are.

class Rec {
  Rec(this.kind, this.id, this.data, this.updatedAt);

  final String kind;
  final String id;
  final Map<String, Object?> data;
  final int updatedAt;

  factory Rec.fromJson(Map<String, Object?> j) =>
      Rec(j['kind'] as String, j['id'] as String, Map<String, Object?>.from(j['data'] as Map), (j['updatedAt'] as num).toInt());

  Map<String, Object?> toJson() => {'kind': kind, 'id': id, 'data': data, 'updatedAt': updatedAt};

  Rec copy({Map<String, Object?>? data, int? updatedAt}) => Rec(kind, id, data ?? this.data, updatedAt ?? this.updatedAt);

  String get s => (data['s'] as String?) ?? 'new';
  bool get gone => data['d'] != null && data['d'] != false && data['d'] != 0;
  String str(String k) => (data[k] as String?) ?? '';
  int num_(String k) => (data[k] as num?)?.toInt() ?? 0;
}

/// A post as the Collector delivered it – per device, never synced.
class Entry {
  Entry({
    required this.id,
    required this.feedId,
    required this.url,
    required this.title,
    this.summary = '',
    this.image = '',
    this.author = '',
    this.publishedAt,
    required this.firstSeen,
  });

  final String id, feedId, url, title, summary, image, author;
  final String? publishedAt;
  final int firstSeen;

  int get time => DateTime.tryParse(publishedAt ?? '')?.millisecondsSinceEpoch ?? firstSeen;

  factory Entry.fromJson(Map<String, Object?> j) => Entry(
        id: j['id'] as String,
        feedId: j['feedId'] as String,
        url: j['url'] as String,
        title: j['title'] as String,
        summary: (j['summary'] as String?) ?? '',
        image: (j['image'] as String?) ?? '',
        author: (j['author'] as String?) ?? '',
        publishedAt: j['publishedAt'] as String?,
        firstSeen: (j['firstSeen'] as num?)?.toInt() ?? 0,
      );

  Map<String, Object?> toJson() => {
        'id': id, 'feedId': feedId, 'url': url, 'title': title, 'summary': summary,
        'image': image, 'author': author, 'publishedAt': publishedAt, 'firstSeen': firstSeen,
      };
}

/// What a list shows: an entry, or the snapshot an item record keeps after the entry left the feed.
class Post {
  Post({required this.id, required this.url, required this.title, required this.feedId, required this.time, this.summary = '', this.image = ''});

  final String id, url, title, feedId, summary, image;
  final int time;
}
