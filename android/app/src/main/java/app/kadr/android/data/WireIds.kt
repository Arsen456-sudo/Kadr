package app.kadr.android.data

import kotlinx.serialization.json.*
import java.util.UUID

object WireIds {
    private val fields = setOf("id", "owner", "entityID", "authorID", "senderID", "recipientID", "parentID", "replyTo", "messageID", "commentID")
    private val lists = setOf("ids", "likes", "blocked", "hiddenAuthors", "pinnedChats")
    private val postResources = setOf("post", "privatePost", "draft", "reaction", "commentPin")
    private val postMaps = setOf("likes", "bookmarks", "comments", "notes", "watches")
    fun canonical(value: String): String = if (value.length == 36) runCatching { UUID.fromString(value).toString() }.getOrDefault(value) else value
    fun normalize(element: JsonElement, field: String = ""): JsonElement = when (element) {
        is JsonObject -> {
            val post = element.containsKey("caption") && (element.containsKey("media") || element.containsKey("file"))
            val resource = (element["resource"] as? JsonPrimitive)?.contentOrNull
            JsonObject(element.entries.associate { (key, value) ->
                val name = if (field in postMaps) key else canonical(key)
                val preserve = (post && key == "id") || (key == "entityID" && resource in postResources)
                name to if (preserve) value else normalize(value, key)
            })
        }
        is JsonArray -> JsonArray(element.map { if (field in lists && it is JsonPrimitive && it.isString) JsonPrimitive(canonical(it.content)) else normalize(it) })
        is JsonPrimitive -> if (field in fields && element.isString) JsonPrimitive(canonical(element.content)) else element
    }
}
