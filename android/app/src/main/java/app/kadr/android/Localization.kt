package app.kadr.android

import android.content.Context
import java.text.NumberFormat
import java.text.ParsePosition
import java.util.Locale

/** Native Android resources follow the selected app/device language, with English fallback. */
object L10n {
    private lateinit var context: Context
    fun initialize(value: Context) { context = value.applicationContext }
    private val locale: Locale get() = context.resources.configuration.locales[0]
    fun text(key: String, arguments: Array<out Any?>): String {
        val id = LocalizedResourceIds.values[key] ?: return key
        val text = context.getString(id)
        if (arguments.isEmpty()) return text
        val formatted = arguments.map { value ->
            when (value) {
                is Number -> NumberFormat.getNumberInstance(locale).format(value)
                null -> ""
                else -> value.toString()
            }
        }.toTypedArray()
        return String.format(locale, text, *formatted)
    }
    fun decimal(text: String): Double? {
        val input = text.trim()
        input.toDoubleOrNull()?.let { return it.takeIf(Double::isFinite) }
        val position = ParsePosition(0)
        val value = NumberFormat.getNumberInstance(locale).parse(input, position)?.toDouble()
        return value?.takeIf { position.index == input.length && it.isFinite() }
    }
}

fun L(key: String, vararg arguments: Any?): String = L10n.text(key, arguments)
