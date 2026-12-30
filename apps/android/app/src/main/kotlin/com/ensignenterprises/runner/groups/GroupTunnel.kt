package com.ensignenterprises.runner.groups

import com.ensignenterprises.runner.core.groups.GroupDoor
import com.ensignenterprises.runner.core.groups.GroupLink
import com.ensignenterprises.runner.tunnel.phone.Link
import com.ensignenterprises.runner.tunnel.phone.Phone
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException

/** Through the tunnel in server/phone, which gomobile makes into a library. */
object TunnelDoor : GroupDoor {
    override fun newKey(): Pair<String, String> = go { Phone.newKey().let { it to Phone.publicKey(it) } }

    override fun link(address: String, secret: String): GroupLink = TunnelLink(go { Phone.open(address, secret) })
}

/** Go's side is safe to call from several threads. */
private class TunnelLink(private val link: Link) : GroupLink {
    override suspend fun send(method: String, path: String, body: ByteArray, seconds: Int): GroupLink.Answer =
        // It waits for the answer, up to `seconds`.
        withContext(Dispatchers.IO) {
            go { link.send(method, path, body, seconds.toLong()) }.let { GroupLink.Answer(it.status.toInt(), it.body ?: ByteArray(0)) }
        }

    override fun close() = link.close()
}

/** Go's errors come as a plain [Exception]. */
@Suppress("TooGenericExceptionCaught")
private inline fun <T> go(work: () -> T): T = try {
    work()
} catch (problem: Exception) {
    throw IOException(problem.message, problem)
}
