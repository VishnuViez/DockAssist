package com.vishnu.dockassist.state

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.longOrNull

// Small readers for data-topic values: `v.str("name")`, `v.arr("items")`, `v["x"].num()`.

operator fun JsonElement?.get(key: String): JsonElement? = (this as? JsonObject)?.get(key)?.takeIf { it !is JsonNull }
operator fun JsonElement?.get(i: Int): JsonElement? = (this as? JsonArray)?.getOrNull(i)

fun JsonElement?.str(): String? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.content
fun JsonElement?.num(): Double? = (this as? JsonPrimitive)?.let { it.doubleOrNull ?: it.content.toDoubleOrNull() }
fun JsonElement?.long(): Long? = (this as? JsonPrimitive)?.let { it.longOrNull ?: it.doubleOrNull?.toLong() }
fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.let { it.booleanOrNull ?: (it.content == "1") }
fun JsonElement?.list(): List<JsonElement> = (this as? JsonArray).orEmpty()
fun JsonElement?.map(): Map<String, JsonElement> = (this as? JsonObject).orEmpty()

fun JsonElement?.str(key: String): String? = this[key].str()
fun JsonElement?.num(key: String): Double? = this[key].num()
fun JsonElement?.long(key: String): Long? = this[key].long()
fun JsonElement?.bool(key: String): Boolean = this[key].bool() ?: false
fun JsonElement?.arr(key: String): List<JsonElement> = this[key].list()

/** The error a Mac data source reported, if any. */
val JsonElement?.error: String? get() = str("error")
