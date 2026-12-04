package app.kadr.android.data

import app.kadr.android.L


import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.util.UUID

val Codec = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false; coerceInputValues = true }
fun newId(): String = UUID.randomUUID().toString()
// Match Foundation.JSONEncoder's reference date (2001-01-01), including chat resources.
fun now(): Double = System.currentTimeMillis() / 1000.0 - 978307200.0

@Serializable data class Profile(val id: String = newId(), val handle: String, val name: String, val bio: String = "", val avatar: String? = null, val portraitFile: String? = null, val bannerFile: String? = null, val portraitRemoteURL: String? = null, val bannerRemoteURL: String? = null, val avatarVideoFile: String? = null, val avatarVideoRemoteURL: String? = null, val avatarRevision: String? = null, val avatarRemoteURL: String? = null, val accountRole:String?=null)
@Serializable data class PostMedia(val id: String = newId(), val kind: String, val file: String, val remoteURL: String? = null)
@Serializable data class PostOptions(val tags: String = "", val location: String = "", val allowsComments: Boolean = true, val onlyMe: Boolean = false, val coverIndex: Int = 0)
@Serializable data class PostExtras(val albumLayout: String = "pages", val photoCaptions: Map<String, String> = emptyMap(), val hideLikeCount: Boolean = false, val trimStart: Double = 0.0, val trimEnd: Double? = null, val coverTime: Double = 0.5, val collageGap: Double = 4.0)
@Serializable data class Post(val id: String = newId(), val authorID: String? = null, val caption: String = "", val file: String = "", val credit: String = "", val media: List<PostMedia> = emptyList(), val options: PostOptions = PostOptions(), val createdAt: Double = now(), val isDraft: Boolean = false, val extras: PostExtras = PostExtras()) {
    val photo: Boolean get() = media.firstOrNull()?.kind == "photo"
    val items: List<PostMedia> get() = media.ifEmpty { listOf(PostMedia(id = id, kind = "video", file = if (authorID == null && file in setOf("bunny", "sintel")) "$file.mp4" else file)) }
}
@Serializable data class Comment(val id: String = newId(), val authorID: String, val text: String, val parentID: String? = null, val likes: Set<String> = emptySet(), val pinned: Boolean = false, val createdAt: Double = now())
@Serializable data class Message(val id: String = newId(), val senderID: String, val recipientID: String, val text: String, @Serializable(with = FoundationDateSerializer::class) val createdAt: Double = now(), val replyTo: String? = null, val reactions: Map<String, String> = emptyMap(), val edited: Boolean = false, val attachmentFile: String? = null, val attachmentKind: String? = null, val attachmentRemoteURL: String? = null, val postID: String? = null)
@Serializable data class Appearance(val theme: String = "atmosphere", val accent: String = "peach", val accentMode: String? = null, val introduction: String = "", val links: List<String> = emptyList(), val pinnedPosts: List<String> = emptyList(), val bannerStart: Double = 0.0, val interests: List<String> = emptyList())
@Serializable data class Preferences(val haptics: Boolean = true, val autoSound: Boolean = false, val playbackRate: Float = 1f, val mediaFilter: String = "all", val messagePermission: String = "following", val blocked: Set<String> = emptySet(), val hiddenPosts: Set<String> = emptySet(), val hiddenAuthors: Set<String> = emptySet(), val preferredTags: Set<String> = emptySet(), val mutedWords: List<String> = emptyList())
@Serializable data class Collection(val id: String = newId(), val title: String, val posts: List<String> = emptyList(), val cover: String? = null)
@Serializable data class Watch(val postID: String, val seconds: Double, val duration: Double, val updatedAt: Double = now())
@Serializable data class QRStyle(val palette: Int = 0, val pattern: Int = 0, val roundedEyes: Boolean = true, val gradientStart: String? = null, val gradientEnd: String? = null)
@Serializable data class ActivityEntry(val id: String, val recipientID: String, val actorID: String, val kind: String, val postID: String? = null, val createdAt: Double = now())
@Serializable data class ConversationSummary(val profile: Profile, val lastMessage: Message)
@Serializable data class Studio(val appearance: Appearance = Appearance(), val preferences: Preferences = Preferences(), val collections: List<Collection> = emptyList(), val notes: Map<String, String> = emptyMap(), val watches: Map<String, Watch> = emptyMap(), val searches: List<String> = emptyList(), val chatDrafts: Map<String, String> = emptyMap(), val pinnedChats: Set<String> = emptySet(), val feedPositions: Map<String, String> = emptyMap(), val searchSort: String = "date", val dailyViews: Map<String, Int>? = null, val dailyWatchedPosts: Map<String, Set<String>>? = null, val qrAppearance: QRStyle? = null)
@Serializable data class ResourceRecord(val owner: String, val resource: String, val entityID: String, val payload: String)
@Serializable data class SyncPage(val records: List<ResourceRecord> = emptyList(), val cursor: Int = 0)
@Serializable data class AppState(val schema: Int = 1, val profiles: List<Profile> = emptyList(), val activeID: String? = null, val posts: List<Post> = emptyList(), val likes: Map<String, Set<String>> = emptyMap(), val bookmarks: Map<String, Set<String>> = emptyMap(), val comments: Map<String, List<Comment>> = emptyMap(), val following: Map<String, Set<String>> = emptyMap(), val messages: List<Message> = emptyList(), val confirmedMessageIDs: Set<String> = emptySet(), val studios: Map<String, Studio> = emptyMap(), val outbox: List<ResourceRecord> = emptyList(), val cursors: Map<String, Int> = emptyMap(), val welcomed: Boolean = false, val cloudMode: Boolean = true, val cloudAccounts: Set<String> = emptySet(), val serverPostIDs: Set<String> = emptySet(), val serverProfileIDs: Set<String> = emptySet(), val activity: List<ActivityEntry> = emptyList()) {
    val active: Profile? get() = profiles.find { it.id.equals(activeID, true) }
    val studio: Studio get() = studios[activeID ?: "guest"] ?: Studio()
    companion object { val samples = listOf(Post(id = "bunny", caption = "Big Buck Bunny • маленька історія великого кролика", file = "bunny", credit = "Blender Foundation · CC BY 3.0"), Post(id = "sintel", caption = "Sintel • подорож, яку хочеться продовжити", file = "sintel", credit = "Blender Foundation · CC BY 3.0")) }
}

object AccountRules {
    fun normalize(handle: String) = handle.trim().removePrefix("@").lowercase(java.util.Locale.ROOT)
    fun validate(handle: String, name: String, profiles: List<Profile>, owner: String? = null): String? {
        val normalized = normalize(handle)
        if (!Regex("[a-z0-9._]{3,30}").matches(normalized)) return L("Нікнейм: 3–30 латинських літер, цифри, крапка або _.")
        if (profiles.any { it.id != owner && it.handle.equals(normalized, true) }) return L("Цей @нікнейм уже зайнятий. Зміни хоча б один символ.")
        if (name.trim().isEmpty() || name.trim().length > 80) return L("Вкажи імʼя від 1 до 80 символів.")
        return null
    }
}
