package com.dreamplayer.app

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * JVM tests for the pure-Kotlin filter-list matcher used by the in-app
 * browser's request interception (ad-block, then media sniff).
 *
 * WHY THIS IS OURS AND NOT A NATIVE ENGINE: the engine that was first chosen
 * (the adblock-rust Kotlin wrapper) declares minSdk 26, and this app runs
 * minSdk 24 because it ships an armeabi-v7a APK for the API-25 Fire TV Stick.
 * Raising minSdk would drop a device the repo supports, tests against and
 * publishes for. So the matcher is pure Kotlin, JVM-testable, with no Android
 * imports.
 *
 * The tests below cover the contract Task 6 consumes:
 *  - host-only rules (the large majority of any real list) matched through an
 *    FNV-1a hash array walked over the request host and its parent domains
 *  - complex rules (path, wildcard, `^` separator, `$domain=`) indexed by
 *    their longest token
 *  - options (`third-party`, type filters, `$important`)
 *  - exceptions (`@@`), with `$important` beating one
 *  - the media override, so a URL the browser is meant to offer as a video is
 *    never blocked
 *  - the response shapes, where a block must be a 403 and never a cached 200
 */
class AdBlockEngineTest {

    // ---- The six tests from the plan, verbatim -------------------------------

    @Test
    fun `host rule blocks a third-party script`() {
        val rs = AdBlockEngine.compile(listOf("||ads.example.com^"))
        assertTrue(
            rs.block(
                BlockRequest("https://ads.example.com/x.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `exception rule wins over the block rule`() {
        val rs = AdBlockEngine.compile(listOf("||ads.example.com^", "@@||ads.example.com^"))
        assertFalse(
            rs.block(
                BlockRequest("https://ads.example.com/x.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `parent domain is matched`() {
        val rs = AdBlockEngine.compile(listOf("||example.com^"))
        assertTrue(
            rs.block(
                BlockRequest("https://cdn.example.com/a.png", "page.test", RequestType.IMAGE, true),
            ),
        )
    }

    @Test
    fun `same-site request is not third-party`() {
        val rs = AdBlockEngine.compile(listOf("||ads.example.com^\$third-party"))
        assertFalse(
            rs.block(
                BlockRequest("https://ads.example.com/a.png", "ads.example.com", RequestType.IMAGE, false),
            ),
        )
    }

    @Test
    fun `path rule with a token index matches`() {
        val rs = AdBlockEngine.compile(listOf("/banner.js"))
        assertTrue(
            rs.block(
                BlockRequest("https://cdn.test/banner.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `a media offer is never blocked`() {
        val rs = AdBlockEngine.compile(listOf("||cdn.example.com^"))
        val r = BlockRequest("https://cdn.example.com/movie.mkv", "page.test", RequestType.MEDIA, true)
        assertTrue(rs.block(r))
        assertFalse(rs.blockUnlessMedia(r, isMediaOffer = true))
    }

    // ---- Response shapes (the Service Worker trap) ---------------------------

    @Test
    fun `a block is a 403 failure and never an empty 200`() {
        val empty = emptyBlock()
        assertEquals("text/plain", empty.mime)
        assertEquals(200, empty.statusCode)

        val failure = failureBlock()
        assertEquals("text/plain", failure.mime)
        assertEquals(403, failure.statusCode)
        // A Service Worker caches a 200, so the page would stay broken after
        // the rule is removed. The block shape is deliberately a failure.
        assertTrue(failure.statusCode >= 400)
    }

    @Test
    fun `blockUnlessMedia delegates when the request is not a media offer`() {
        val rs = AdBlockEngine.compile(listOf("||cdn.example.com^"))
        val r = BlockRequest("https://cdn.example.com/track.js", "page.test", RequestType.SCRIPT, true)
        assertTrue(rs.blockUnlessMedia(r, isMediaOffer = false))
        assertFalse(
            rs.blockUnlessMedia(r.copy(url = "https://ok.test/track.js"), isMediaOffer = false),
        )
    }

    // ---- Host matching -------------------------------------------------------

    @Test
    fun `bare host with no path is blocked`() {
        val rs = AdBlockEngine.compile(listOf("||ads.example.com^"))
        assertTrue(
            rs.block(BlockRequest("https://ads.example.com", "page.test", RequestType.DOCUMENT, true)),
        )
        // A host that is not on a domain boundary is not the same host.
        assertFalse(
            rs.block(BlockRequest("https://notads.example.com/", "page.test", RequestType.IMAGE, true)),
        )
    }

    @Test
    fun `multiple parent levels are walked`() {
        val rs = AdBlockEngine.compile(listOf("||example.com^"))
        assertTrue(
            rs.block(
                BlockRequest("https://a.b.example.com/x.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `host rules are case insensitive and port free`() {
        val rs = AdBlockEngine.compile(listOf("||ADS.example.com^"))
        assertTrue(
            rs.block(
                BlockRequest("https://ads.example.com:8080/x.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `bare host rule without a caret still stops at the domain boundary`() {
        val rs = AdBlockEngine.compile(listOf("||ads.example.com"))
        assertTrue(
            rs.block(BlockRequest("https://ads.example.com/x.js", "page.test", RequestType.SCRIPT, true)),
        )
        assertFalse(
            rs.block(BlockRequest("https://notads.example.com/x.js", "page.test", RequestType.SCRIPT, true)),
        )
    }

    @Test
    fun `first-party host rule still blocks`() {
        // No `third-party` option means the rule applies to both sides.
        val rs = AdBlockEngine.compile(listOf("||ads.example.com^"))
        assertTrue(
            rs.block(
                BlockRequest("https://ads.example.com/x.js", "ads.example.com", RequestType.SCRIPT, false),
            ),
        )
        // `~third-party` inverts it: the rule then applies ONLY to first-party
        // requests, so it blocks the same-site one and not the third-party one.
        val own = AdBlockEngine.compile(listOf("||ads.example.com^\$~third-party"))
        assertTrue(
            own.block(
                BlockRequest("https://ads.example.com/x.js", "ads.example.com", RequestType.SCRIPT, false),
            ),
        )
        assertFalse(
            own.block(
                BlockRequest("https://ads.example.com/x.js", "other.test", RequestType.SCRIPT, true),
            ),
        )
    }

    // ---- Complex rules -------------------------------------------------------

    @Test
    fun `wildcard rule matches`() {
        val rs = AdBlockEngine.compile(listOf("*banner*"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/a/banner/b.png", "page.test", RequestType.IMAGE, true)),
        )
    }

    @Test
    fun `caret separator does not match inside a word`() {
        val rs = AdBlockEngine.compile(listOf("/ads^"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/ads/x.png", "page.test", RequestType.IMAGE, true)),
        )
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/adsense/x.png", "page.test", RequestType.IMAGE, true)),
        )
    }

    @Test
    fun `start and end anchors match the exact url`() {
        val rs = AdBlockEngine.compile(listOf("|https://cdn.test/images/1.jpg"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/images/1.jpg", "page.test", RequestType.IMAGE, true)),
        )
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/images/2.jpg", "page.test", RequestType.IMAGE, true)),
        )

        val tail = AdBlockEngine.compile(listOf("swf|"))
        assertTrue(
            tail.block(BlockRequest("https://cdn.test/x.swf", "page.test", RequestType.OTHER, true)),
        )
        assertFalse(
            tail.block(BlockRequest("https://cdn.test/x.swf?v=1", "page.test", RequestType.OTHER, true)),
        )
    }

    @Test
    fun `complex rules honor the third-party option`() {
        val rs = AdBlockEngine.compile(listOf("swf^\$third-party"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/a.swf?x=1", "page.test", RequestType.OTHER, true)),
        )
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/a.swf?x=1", "cdn.test", RequestType.OTHER, false)),
        )
    }

    @Test
    fun `domain option scopes a complex rule to the page host`() {
        val rs = AdBlockEngine.compile(listOf("/banner.js\$domain=page.test"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/banner.js", "page.test", RequestType.SCRIPT, true)),
        )
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/banner.js", "sub.page.test", RequestType.SCRIPT, true)),
        )
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/banner.js", "other.test", RequestType.SCRIPT, true)),
        )
        // An excluded domain never matches.
        val excl = AdBlockEngine.compile(listOf("/banner.js\$domain=~other.test"))
        assertTrue(
            excl.block(BlockRequest("https://cdn.test/banner.js", "page.test", RequestType.SCRIPT, true)),
        )
        assertFalse(
            excl.block(BlockRequest("https://cdn.test/banner.js", "other.test", RequestType.SCRIPT, true)),
        )
    }

    @Test
    fun `exception rule wins over a complex block rule`() {
        val rs = AdBlockEngine.compile(listOf("/banner.js", "@@/banner.js^"))
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/banner.js", "page.test", RequestType.SCRIPT, true)),
        )
    }

    @Test
    fun `important beats an exception`() {
        val rs = AdBlockEngine.compile(listOf("/banner.js\$important", "@@/banner.js^"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/banner.js", "page.test", RequestType.SCRIPT, true)),
        )
        // And on the host side.
        val host = AdBlockEngine.compile(listOf("||ads.example.com^\$important", "@@||ads.example.com^"))
        assertTrue(
            host.block(BlockRequest("https://ads.example.com/x.js", "page.test", RequestType.SCRIPT, true)),
        )
    }

    @Test
    fun `an important complex rule beats an exception even when a host rule also hits`() {
        // The host scan used to return early on a normal hit, so the complex
        // rules - including the `$important` one that beats the exception -
        // were never evaluated and the allowance won.
        val rs =
            AdBlockEngine.compile(
                listOf("||ads.example.com^", "/banner.js\$important", "@@/banner.js^"),
            )
        assertTrue(
            rs.block(
                BlockRequest("https://ads.example.com/banner.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
        // Without `important` the exception still wins, so the fast path is
        // not simply gone.
        val plain =
            AdBlockEngine.compile(listOf("||ads.example.com^", "/banner.js", "@@/banner.js^"))
        assertFalse(
            plain.block(
                BlockRequest("https://ads.example.com/banner.js", "page.test", RequestType.SCRIPT, true),
            ),
        )
    }

    // ---- Options and unsupported syntax --------------------------------------

    @Test
    fun `type options filter the request type`() {
        val script = AdBlockEngine.compile(listOf("/banner.js\$script"))
        assertTrue(
            script.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.SCRIPT, true)),
        )
        assertFalse(
            script.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.IMAGE, true)),
        )

        val notScript = AdBlockEngine.compile(listOf("/banner.js\$~script"))
        assertFalse(
            notScript.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.SCRIPT, true)),
        )
        assertTrue(
            notScript.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.IMAGE, true)),
        )
    }

    @Test
    fun `comments cosmetic rules and unknown options are ignored`() {
        val rs =
            AdBlockEngine.compile(
                listOf(
                    "! an EasyList comment",
                    "[Adblock Plus 2.0]",
                    "##.ad-banner",
                    "#@##.ad-banner",
                    "/banner.js\$popup",
                    "/banner.js\$csp=script-src 'none'",
                    "",
                    "   ",
                ),
            )
        assertFalse(rs.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.SCRIPT, true)))
    }

    @Test
    fun `an unknown option line is skipped and the rest of the list still compiles`() {
        // `$popup` cannot be evaluated from a request we cannot identify as a
        // popup, so the whole line is dropped instead of guessed at.
        val rs =
            AdBlockEngine.compile(
                listOf(
                    "/banner.js\$popup",
                    "/banner.js\$denyallow=example.com",
                    "||ads.example.com^",
                ),
            )
        assertFalse(rs.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.SCRIPT, true)))
        assertTrue(rs.block(BlockRequest("https://ads.example.com/x.js", "p.test", RequestType.SCRIPT, true)))
        // The asymmetry is deliberate: the SAME unsupported option on a BLOCK
        // rule still drops it, because a guess could block the wrong URL.
        val host = AdBlockEngine.compile(listOf("||ads.example.com^\$popup"))
        assertFalse(
            host.block(BlockRequest("https://ads.example.com/x.js", "p.test", RequestType.SCRIPT, true)),
        )
    }

    @Test
    fun `a hostile pattern is rejected instead of compiled`() {
        // Metacharacters are escaped, so the unbalanced bracket is a literal
        // match, and the over-long one is dropped by the pattern-length cap.
        // Neither may take the list down with it.
        val long = "/x" + "y".repeat(4000)
        val rs = AdBlockEngine.compile(listOf("*unterminated(", long, "||ads.example.com^"))
        assertTrue(rs.block(BlockRequest("https://ads.example.com/x.js", "p.test", RequestType.SCRIPT, true)))
    }

    @Test
    fun `the always-check list is capped`() {
        // Rules whose only content is `^` have no indexable token, so they land
        // in the always-check bucket. It is capped at 500 so a hostile or
        // oversized list cannot put thousands of regexes in the hot path.
        val lines = List(501) { "^" }
        val rs = AdBlockEngine.compile(lines)
        assertEquals(500, rs.alwaysCheckCount)
        assertTrue(rs.block(BlockRequest("https://cdn.test/x.js", "p.test", RequestType.SCRIPT, true)))
    }

    @Test
    fun `the exception always-check list is capped too`() {
        // The block always-check list is capped; the exception one must be,
        // or a list could put unbounded regexes on every block hit. All-digit
        // paths index nothing, so every line lands in the always-check bucket.
        val lines = (1..501).map { "@@/$it^" } + "||cdn.test^"
        val rs = AdBlockEngine.compile(lines)
        // The 501st exception rule is the one dropped, so the request it
        // would have allowed is blocked.
        assertTrue(
            rs.block(
                BlockRequest("https://cdn.test/501/x.js", "p.test", RequestType.SCRIPT, true),
            ),
        )
        // An exception inside the cap still allows.
        assertFalse(
            rs.block(
                BlockRequest("https://cdn.test/500/x.js", "p.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `an exception with an unsupported option is kept as an allowance`() {
        // Dropping an exception fails the WRONG way: the block rule it was
        // meant to allow then fires. `$popup` cannot be evaluated from a
        // request, so the option is ignored instead of dropping the line.
        val rs =
            AdBlockEngine.compile(listOf("@@/banner.js\$popup", "/banner.js"))
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.SCRIPT, true)),
        )
        // Same for the host form, which real whitelist sections use heavily.
        val host =
            AdBlockEngine.compile(listOf("@@||ads.example.com^\$popup", "||ads.example.com^"))
        assertFalse(
            host.block(
                BlockRequest("https://ads.example.com/x.js", "p.test", RequestType.SCRIPT, true),
            ),
        )
    }

    @Test
    fun `an unsupported option on an exception does not drop its supported options`() {
        // Guessing at `$popup` is not needed: the supported `third-party`
        // option still scopes the allowance, only the unevaluable one is
        // ignored.
        val rs =
            AdBlockEngine.compile(listOf("@@/banner.js\$popup,third-party", "/banner.js"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/banner.js", "cdn.test", RequestType.SCRIPT, false)),
        )
        assertFalse(
            rs.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.SCRIPT, true)),
        )
    }

    // ---- A realistic list excerpt --------------------------------------------

    @Test
    fun `a short list excerpt behaves`() {
        val excerpt =
            listOf(
                "! the usual header",
                "[Adblock Plus 2.0]",
                "||doubleclick.net^",
                "||ads.example.org^\$third-party",
                "/banner.js",
                "@@||ads.example.org/allowed^",
                "##.ad",
            )
        val rs = AdBlockEngine.compile(excerpt)
        // A bare host-only rule blocks on either side of the third-party line.
        assertTrue(
            rs.block(BlockRequest("https://doubleclick.net/x.js", "page.test", RequestType.SCRIPT, true)),
        )
        // A third-party-scoped host rule only fires for third-party requests.
        assertTrue(
            rs.block(BlockRequest("https://ads.example.org/x.png", "page.test", RequestType.IMAGE, true)),
        )
        assertFalse(
            rs.block(BlockRequest("https://ads.example.org/x.png", "ads.example.org", RequestType.IMAGE, false)),
        )
        // The exception excuses its own path, even though /banner.js also hits.
        assertFalse(
            rs.block(BlockRequest("https://ads.example.org/allowed/banner.js", "ads.example.org", RequestType.SCRIPT, false)),
        )
        // And the path rule still blocks anywhere else.
        assertTrue(
            rs.block(BlockRequest("https://page.test/banner.js", "page.test", RequestType.SCRIPT, false)),
        )
        assertFalse(
            rs.block(BlockRequest("https://page.test/keep.js", "page.test", RequestType.SCRIPT, false)),
        )
    }

    @Test
    fun `exception only excuses its own rule`() {
        val rs =
            AdBlockEngine.compile(
                listOf("||a.example.com^", "||b.example.com^", "@@||a.example.com^"),
            )
        assertFalse(rs.block(BlockRequest("https://a.example.com/x.js", "p.test", RequestType.SCRIPT, true)))
        assertTrue(rs.block(BlockRequest("https://b.example.com/x.js", "p.test", RequestType.SCRIPT, true)))
    }

    @Test
    fun `the all type option and protocol-relative urls match`() {
        val rs = AdBlockEngine.compile(listOf("/banner.js\$all"))
        assertTrue(
            rs.block(BlockRequest("https://cdn.test/banner.js", "p.test", RequestType.FONT, true)),
        )
        // The other engines hand the browser loopback URLs without a scheme.
        val rel = AdBlockEngine.compile(listOf("||ads.example.com^"))
        assertTrue(
            rel.block(BlockRequest("//ads.example.com/x.js", "p.test", RequestType.SCRIPT, true)),
        )
    }

    // ---- Concurrency ---------------------------------------------------------

    @Test
    fun `matching is safe when run concurrently off the ui thread`() {
        // shouldInterceptRequest is called off the UI thread, and the web view
        // issues several requests in parallel, so the lazily compiled regexes
        // must be race-free and the result must never depend on who got there
        // first.
        val rs =
            AdBlockEngine.compile(
                listOf(
                    "||ads.example.com^",
                    "/banner.js",
                    "*tracker*",
                    "@@||ads.example.com^\$domain=page.test",
                ),
            )
        val unblocked = AtomicInteger()
        val threads = 8
        val start = CountDownLatch(1)
        val done = CountDownLatch(threads)
        val problems = AtomicInteger()
        for (t in 0 until threads) {
            Thread {
                    start.await()
                    try {
                        repeat(200) { i ->
                            val req =
                                BlockRequest(
                                    "https://cdn.test/banner.js?i=$i",
                                    "page.test",
                                    RequestType.SCRIPT,
                                    true,
                                )
                            if (!rs.block(req)) unblocked.incrementAndGet()
                            if (rs.block(BlockRequest("https://ok.test/keep.js", "page.test", RequestType.SCRIPT, true))) {
                                problems.incrementAndGet()
                            }
                        }
                    } catch (_: Throwable) {
                        problems.incrementAndGet()
                    } finally {
                        done.countDown()
                    }
                }
                .start()
        }
        start.countDown()
        assertTrue(done.await(30, TimeUnit.SECONDS))
        assertEquals(0, problems.get())
        assertEquals(0, unblocked.get())
    }
}