import 'package:flutter/foundation.dart';

/// Ringkasan satu forum atau pengumuman dalam mata kuliah SPADA (`/mod/forum/index.php`).
@immutable
class CourseForumInfo {
  const CourseForumInfo({
    required this.forumId,
    this.cmid,
    required this.name,
    this.description = '',
    this.discussionsCount = 0,
    required this.url,
    this.isAnnouncementForum = false,
  });

  final int forumId;
  final String? cmid;
  final String name;
  final String description;
  final int discussionsCount;
  final String url;
  final bool isAnnouncementForum;
}

/// Ringkasan satu topik diskusi dalam forum SPADA (`/mod/forum/view.php`).
@immutable
class CourseForumDiscussion {
  const CourseForumDiscussion({
    required this.discussionId,
    required this.forumId,
    required this.subject,
    required this.url,
    required this.authorName,
    this.authorAvatarUrl,
    this.createdAt,
    this.createdLabel = '',
    this.lastPostAuthor,
    this.lastPostAt,
    this.lastPostLabel = '',
    this.replyCount = 0,
    this.isPinned = false,
    this.isLocked = false,
    this.unreadCount = 0,
  });

  final int discussionId;
  final int forumId;
  final String subject;
  final String url;
  final String authorName;
  final String? authorAvatarUrl;
  final int? createdAt;
  final String createdLabel;
  final String? lastPostAuthor;
  final int? lastPostAt;
  final String lastPostLabel;
  final int replyCount;
  final bool isPinned;
  final bool isLocked;
  final int unreadCount;
}

/// Berkas lampiran dalam kiriman forum SPADA.
@immutable
class CourseForumAttachment {
  const CourseForumAttachment({
    required this.filename,
    required this.url,
  });

  final String filename;
  final String url;
}

/// Satu pesan/kiriman dalam utas diskusi forum SPADA (`/mod/forum/discuss.php`).
@immutable
class CourseForumPost {
  const CourseForumPost({
    required this.postId,
    this.parentPostId,
    this.depth = 0,
    required this.subject,
    required this.authorName,
    this.authorAvatarUrl,
    this.postedAt,
    this.postedLabel = '',
    required this.bodyText,
    this.imageUrls = const <String>[],
    this.attachments = const <CourseForumAttachment>[],
    this.permalinkUrl,
    this.isInitialPost = false,
  });

  final int postId;
  final int? parentPostId;
  final int depth;
  final String subject;
  final String authorName;
  final String? authorAvatarUrl;
  final int? postedAt;
  final String postedLabel;
  final String bodyText;
  final List<String> imageUrls;
  final List<CourseForumAttachment> attachments;
  final String? permalinkUrl;
  final bool isInitialPost;
}

@immutable
class CourseForumIndexReport {
  const CourseForumIndexReport({
    required this.remoteCourseId,
    required this.courseName,
    required this.forums,
    required this.fetchedAt,
  });

  final int remoteCourseId;
  final String courseName;
  final List<CourseForumInfo> forums;
  final int fetchedAt;
}

@immutable
class CourseForumIndexFetchResult {
  const CourseForumIndexFetchResult({
    required this.ok,
    this.authExpired = false,
    this.report,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final CourseForumIndexReport? report;
  final String? errorMessage;
}

@immutable
class CourseForumDiscussionsReport {
  const CourseForumDiscussionsReport({
    required this.forumId,
    required this.forumName,
    this.introText = '',
    required this.discussions,
    required this.fetchedAt,
  });

  final int forumId;
  final String forumName;
  final String introText;
  final List<CourseForumDiscussion> discussions;
  final int fetchedAt;
}

@immutable
class CourseForumDiscussionsFetchResult {
  const CourseForumDiscussionsFetchResult({
    required this.ok,
    this.authExpired = false,
    this.report,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final CourseForumDiscussionsReport? report;
  final String? errorMessage;
}

@immutable
class CourseForumThreadReport {
  const CourseForumThreadReport({
    required this.discussionId,
    required this.subject,
    required this.posts,
    required this.fetchedAt,
  });

  final int discussionId;
  final String subject;
  final List<CourseForumPost> posts;
  final int fetchedAt;
}

@immutable
class CourseForumThreadFetchResult {
  const CourseForumThreadFetchResult({
    required this.ok,
    this.authExpired = false,
    this.report,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final CourseForumThreadReport? report;
  final String? errorMessage;
}
