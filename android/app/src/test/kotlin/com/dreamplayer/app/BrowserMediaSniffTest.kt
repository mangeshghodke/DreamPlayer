package com.dreamplayer.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for the browser view's media sniff - the Kotlin mirror of
 * `lib/services/browser_media_intent.dart`'s `classifyMediaUrl` - and for the
 * two blocked-response shapes Task 4's matcher hands over.
 *
 * WHY THE DECISION IS MIRRORED AND NOT SHARED: the Dart side owns the classifier
 * because the sheet and the handoff are Dart, but Android's request interception
 * has to decide on its own, off the UI thread, for every subresource a page
 * pulls. Two implementations of the same rules is a cost; two implementations
 * that DRIFT is the failure mode, so the order of the rules and every list of
 * extensions below are pinned here against the Dart module.
 *
 * THE ORDER IS THE FEATURE. A playing HLS stream pulls its `.m3u8` manifest
 * first and then hundreds of `.ts` / `.m4s` segments. `.ts`, `.m4s`, `.aac` and
 * `.m3u8` are all playable extensions, so if the manifest and segment tests did
 * not run before the general extension test, one stream would offer every
 * fragment as a separate video.
 *
 * The blocked-response shapes are asserted on their DATA, never on a
 * `WebResourceResponse`: `unitTests.isReturnDefaultValues = true` makes the
 * Android stub return default field values, so a status code read off the real
 * object is 0 in a plain JUnit run. That is the whole reason
 * [BlockedResponseShape] exists as a data class.
 */
class BrowserMediaSniffTest {

    // ---- The five from the plan, verbatim -----------------------------------

    @Test
    fun `an HLS manifest is a playlist, not a plain offer`() {
        assertEquals(
            "playlist",
            mediaSniffDecision(
                url = "https://v.example/index.m3u8",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/watch/1",
            ),
        )
    }

    @Test
    fun `a transport stream segment is never an offer`() {
        // Hundreds of these arrive behind one manifest; offering them floods
        // the sheet and none of them is a whole file.
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://v.example/seg00001.ts",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/watch/1",
            ),
        )
    }

    @Test
    fun `a direct mkv link is an offer`() {
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://h.example/Movies/Avengers.mkv",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `an attachment disposition with a media filename is an offer`() {
        // The signed-link shape: the URL carries no extension at all and the
        // filename lives only in the disposition.
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://r2.example/Avengers?X-Amz-Expires=28800",
                contentType = "application/octet-stream",
                disposition = "attachment; filename=\"Avengers.2026.mkv\"",
                pageUrl = "https://r2.example/",
            ),
        )
    }

    @Test
    fun `the page's own document is not an offer`() {
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://h.example/watch/123",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/watch/123",
            ),
        )
    }

    // ---- The blocked-response shapes ----------------------------------------

    @Test
    fun `emptyBlock is the 200 shape that only exists to satisfy the interface`() {
        val shape = emptyBlock()
        assertEquals("text/plain", shape.mime)
        assertEquals("utf-8", shape.encoding)
        assertEquals(200, shape.statusCode)
    }

    @Test
    fun `failureBlock is a 403, never a cached 200`() {
        val shape = failureBlock()
        assertEquals("text/plain", shape.mime)
        assertEquals(403, shape.statusCode)
        assertEquals("Forbidden", shape.reason)
    }

    // ---- Manifest and segment extensions ------------------------------------

    @Test
    fun `dash and strm manifests are playlists too`() {
        for (ext in listOf("m3u8", "mpd", "strm")) {
            assertEquals(
                "playlist for .$ext",
                "playlist",
                mediaSniffDecision(
                    url = "https://v.example/index.$ext",
                    contentType = null,
                    disposition = null,
                    pageUrl = "https://h.example/",
                ),
            )
        }
    }

    @Test
    fun `every segment extension is excluded, and aac counts`() {
        // `.aac` is an audio extension the player opens, but inside a stream it
        // is raw ADTS audio - a fragment, not a file.
        for (ext in listOf("ts", "m4s", "cmfv", "cmfa", "aac")) {
            assertEquals(
                "none for .$ext",
                "none",
                mediaSniffDecision(
                    url = "https://v.example/frag.$ext",
                    contentType = null,
                    disposition = null,
                    pageUrl = "https://h.example/",
                ),
            )
        }
    }

    @Test
    fun `a segment extension loses to nothing - the manifest test runs first`() {
        // `.m3u8` is itself a playable video extension, which is exactly why the
        // manifest test has to run before the general extension test.
        assertTrue(".m3u8".isPlayableForSniff())
        assertEquals(
            "playlist",
            mediaSniffDecision(
                url = "https://v.example/index.m3u8",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    // ---- Inert targets and the page document --------------------------------

    @Test
    fun `data and blob urls are never offers`() {
        for (url in listOf("data:video/mp4;base64,AAAA", "blob:https://h.example/uuid")) {
            assertEquals(
                "none for $url",
                "none",
                mediaSniffDecision(
                    url = url,
                    contentType = "video/mp4",
                    disposition = null,
                    pageUrl = "https://h.example/",
                ),
            )
        }
    }

    @Test
    fun `an empty or blank url is never an offer`() {
        for (url in listOf("", "   ")) {
            assertEquals(
                "none for '$url'",
                "none",
                mediaSniffDecision(
                    url = url,
                    contentType = "video/mp4",
                    disposition = null,
                    pageUrl = "https://h.example/",
                ),
            )
        }
    }

    @Test
    fun `the page document matches with a different fragment or query`() {
        // The page's own URL is reported identically by both native sides; a
        // trailing `#` or a changed query is still the same document.
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://h.example/watch/123#t=10",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/watch/123",
            ),
        )
    }

    @Test
    fun `a different document on the same host is not the page itself`() {
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://h.example/movie.mkv",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    // ---- Extension, content-type and disposition paths ----------------------

    @Test
    fun `audio files are offers as well as video`() {
        for (ext in listOf("mkv", "mp4", "m4a", "flac", "opus", "mka")) {
            assertEquals(
                "offer for .$ext",
                "offer",
                mediaSniffDecision(
                    url = "https://h.example/track.$ext",
                    contentType = null,
                    disposition = null,
                    pageUrl = "https://h.example/",
                ),
            )
        }
    }

    @Test
    fun `a query string and percent escapes do not hide the extension`() {
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://h.example/a%2Emkv?token=1",
                contentType = null,
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `a media content type offers an extensionless url`() {
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://h.example/stream",
                contentType = "video/mp4; codecs=\"avc1.4d401f\"",
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `a manifest content type offers an extensionless url`() {
        // Mirrors the Dart classifier exactly: the manifest content types are
        // also media content types, so an extensionless manifest URL is an
        // offer. Which KIND of offer the sheet shows is derived on the Dart
        // side, from the same URL and disposition.
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://v.example/manifest",
                contentType = "application/vnd.apple.mpegurl",
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `an image content type is not an offer`() {
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://h.example/pixel",
                contentType = "image/gif",
                disposition = null,
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `an inline disposition names nothing`() {
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://r2.example/Avengers?X-Amz-Expires=28800",
                contentType = "application/octet-stream",
                disposition = "inline; filename=\"Avengers.2026.mkv\"",
                pageUrl = "https://r2.example/",
            ),
        )
    }

    @Test
    fun `an attachment with a non-media filename is not an offer`() {
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://h.example/readme",
                contentType = "application/octet-stream",
                disposition = "attachment; filename=\"readme.pdf\"",
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `an attachment filename survives rfc 5987 and bare spellings`() {
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://r2.example/x",
                contentType = null,
                disposition = "attachment; filename*=UTF-8''Avengers%20%282026%29.mkv",
                pageUrl = "https://r2.example/",
            ),
        )
        assertEquals(
            "offer",
            mediaSniffDecision(
                url = "https://r2.example/x",
                contentType = null,
                disposition = "attachment; filename=Avengers.2026.mkv",
                pageUrl = "https://r2.example/",
            ),
        )
    }

    @Test
    fun `an audio segment inside an attachment name is still a segment decision`() {
        // The disposition's filename is only consulted for the general
        // extension test; a manifest or segment PATH still wins first.
        assertEquals(
            "none",
            mediaSniffDecision(
                url = "https://v.example/frag.ts",
                contentType = "video/mp2t",
                disposition = "attachment; filename=\"whole.mkv\"",
                pageUrl = "https://h.example/",
            ),
        )
    }

    @Test
    fun `blockUnlessMedia never blocks the media the user came for`() {
        // Ordering contract with the interceptor: the matcher runs FIRST, and
        // the media check wins. A filter list that mislists a media CDN must
        // still let the offer through.
        val rules = AdBlockEngine.compile(listOf("||media.example.com^"))
        val request = BlockRequest(
            url = "https://media.example.com/a.mkv",
            pageHost = "page.test",
            type = RequestType.MEDIA,
            thirdParty = true,
        )
        assertTrue(rules.block(request))
        assertFalse(rules.blockUnlessMedia(request, isMediaOffer = true))
        // ... and a non-media URL on the same host is still blocked.
        assertTrue(
            rules.blockUnlessMedia(
                BlockRequest(
                    url = "https://media.example.com/pixel.gif",
                    pageHost = "page.test",
                    type = RequestType.IMAGE,
                    thirdParty = true,
                ),
                isMediaOffer = false,
            ),
        )
    }

    /** Local alias, so the test states the extension rule it relies on. */
    private fun String.isPlayableForSniff(): Boolean =
        mediaSniffDecision(
            url = "https://h.example/x$this",
            contentType = null,
            disposition = null,
            pageUrl = "https://h.example/",
        ) != "none"
}