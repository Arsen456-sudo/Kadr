package app.kadr.android

import app.kadr.android.data.*
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import java.net.SocketTimeoutException

class DiagnosticsAndIdentityTest {
    private val upper = "DFA570BB-2040-4C2F-BC31-0B28C860A31D"
    @Test fun opaquePostIDsRemainUnchanged() {
        val value = WireIds.normalize(Json.parseToJsonElement("""{"id":"$upper","caption":"post","file":"photo.jpg","authorID":"$upper"}""")).jsonObject
        assertEquals(upper, value["id"]!!.jsonPrimitive.content)
        assertEquals(upper.lowercase(), value["authorID"]!!.jsonPrimitive.content)
        val reference = WireIds.normalize(Json.parseToJsonElement("""{"postID":"$upper","id":"$upper"}""")).jsonObject
        assertEquals(upper, reference["postID"]!!.jsonPrimitive.content)
        assertEquals(upper.lowercase(), reference["id"]!!.jsonPrimitive.content)
    }
    @Test fun serverErrorsDoNotExposePayloads() {
        val failure = AppFailure.http(403, """{"error":"private-message-and-token","requestId":"invalid-secret","diagnosticCode":"KDR-7001"}""", null, "chat.send")
        assertEquals("KDR-7001", failure.code)
        assertFalse(failure.retryable)
        assertNull(failure.requestID)
        assertFalse(failure.report("test").contains("private-message"))
        assertFalse(failure.report("test").contains("invalid-secret"))
    }
    @Test fun transientAndTerminalErrorsDiffer() {
        assertTrue(AppFailure.wrap(SocketTimeoutException("private-url")).retryable)
        assertFalse(AppFailure.http(401, "{}", null, "auth.session").retryable)
        assertTrue(AppFailure.http(503, "{}", null, "chat.send").retryable)
    }
}
