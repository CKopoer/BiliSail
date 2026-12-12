package dev.bilisail.bilisail

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.BinaryMessenger.BinaryMessageHandler
import io.flutter.plugin.common.BinaryMessenger.BinaryReply
import io.flutter.plugin.common.FlutterException
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.ByteBuffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceCapabilitiesChannelTest {
    private val codec = StandardMethodCodec.INSTANCE
    private var handler: BinaryMessageHandler? = null
    private val changes = mutableListOf<MethodCall>()
    private val messenger = object : BinaryMessenger {
        override fun setMessageHandler(channel: String, value: BinaryMessageHandler?) {
            assertEquals("dev.bilisail.bilisail/device", channel)
            handler = value
        }

        override fun send(channel: String, message: ByteBuffer?, callback: BinaryReply?) {
            assertEquals("dev.bilisail.bilisail/device", channel)
            changes.add(codec.decodeMethodCall(checkNotNull(message).apply { flip() }))
        }

        override fun send(channel: String, message: ByteBuffer?) = send(channel, message, null)
    }

    private fun request(method: String = "capabilities"): Any? {
        var reply: ByteBuffer? = null
        val request = codec.encodeMethodCall(MethodCall(method, null)).apply { flip() }
        checkNotNull(handler).onMessage(request) { reply = it }
        return reply?.let { codec.decodeEnvelope(it.apply { flip() }) }
    }

    @Test fun deduplicatesAcrossRebindingAndIgnoresDetachedCallbacks() {
        val channel = DeviceCapabilitiesChannel(messenger)
        val first = mapOf("television" to false, "abis" to listOf("armeabi-v7a"))
        val second = first + ("television" to true)
        channel.bind { first }
        assertNull(request("write"))
        assertEquals(first, request())
        channel.refresh()
        channel.unbind()
        assertNull(handler)
        channel.refresh()
        channel.bind { first.toMap() }
        assertTrue(changes.isEmpty())
        channel.unbind()
        channel.bind { second }
        channel.refresh()
        assertEquals("capabilitiesChanged", changes.single().method)
        assertEquals(second, changes.single().arguments)
        assertEquals(second, request())
    }

    @Test fun reportsProbeFailureAndCanRecoverOnNextConfiguration() {
        val channel = DeviceCapabilitiesChannel(messenger)
        var fail = true
        channel.bind { if (fail) error("unavailable") else mapOf("api" to 28) }
        val error = runCatching { request() }.exceptionOrNull() as FlutterException
        assertEquals("probe_failed", error.code)
        channel.refresh()
        assertTrue(changes.isEmpty())
        fail = false
        channel.refresh()
        assertEquals(mapOf("api" to 28), changes.single().arguments)
    }
}
