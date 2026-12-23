package com.promptaway.android

import java.net.URI
import java.net.URLDecoder

/** The link in the Mac's QR code: `http://<address>:<port>/pair#pair=<code>`. */
data class PairLink(val host: String, val port: Int, val code: String) {
    companion object {
        fun parse(text: String): PairLink? = runCatching {
            var link = text.trim()
            if (link.startsWith("promptaway:")) link = URLDecoder.decode(link.substringAfter("link=", ""), "UTF-8")
            val uri = URI(link)
            val code = uri.fragment.orEmpty().substringAfter("pair=", "")
            if (uri.scheme != "http" || code.length < 8 || !isPrivate(uri.host)) null
            else PairLink(uri.host, if (uri.port > 0) uri.port else 4587, code)
        }.getOrNull()

        private fun bytes(host: String): List<Int>? =
            host.split(".").map { it.toIntOrNull() ?: return null }.takeIf { p -> p.size == 4 && p.all { it in 0..255 } }

        /** Traffic is plain HTTP, so it may only go to private networks. Tailscale encrypts its own. */
        fun isPrivate(host: String): Boolean {
            if (host.endsWith(".ts.net")) return true
            val (a, b) = bytes(host) ?: return false
            return a == 127 || isTailscale(host) || isLocalNetwork(host)
        }

        fun isTailscale(host: String): Boolean = host.endsWith(".ts.net") || bytes(host)?.let { it[0] == 100 && it[1] in 64..127 } == true

        /** Android 17 asks the person before an app may reach these. */
        fun isLocalNetwork(host: String): Boolean = bytes(host)?.let { (a, b) -> a == 10 || (a == 172 && b in 16..31) || (a == 192 && b == 168) } == true
    }
}
