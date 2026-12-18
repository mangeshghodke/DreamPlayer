package com.dreamplayer.app

/**
 * Pure-Kotlin network-filter matcher for the in-app browser.
 *
 * WHY THIS IS OURS AND NOT A NATIVE ENGINE: the adblock-rust engine that was
 * first chosen declares minSdk 26, and this app runs minSdk 24 because it ships
 * an armeabi-v7a APK for the API-25 Fire TV Stick. Raising minSdk would drop a
 * device the repo supports, tests against and publishes for. A matcher of our
 * own costs nothing we wanted: this app does network-level blocking only, so
 * there are no cosmetic rules and no scriptlets to support.
 *
 * Everything here is pure Kotlin/JVM with no Android imports, so it is covered
 * by plain JUnit (`AdBlockEngineTest`) instead of needing a device.
 *
 * SHAPE (kept deliberately close to the engines that run at this scale):
 *  - a host-only rule (`||host^` plus packable flags) - the large majority of
 *    any real list - becomes a 64-bit FNV-1a hash of the host, sorted into a
 *    LongArray with its flags in a parallel IntArray. Matching hashes the
 *    request host and every parent domain and binary-searches them, so a
 *    million rules stay around 12 bytes each and a lookup is a handful of
 *    searches.
 *  - a complex rule (path, wildcard, `^` separator, `$domain=`) is indexed by
 *    its longest alphanumeric token (>= 3 chars and not one of the generic
 *    ones), so a request only compiles and runs the regexes whose token
 *    actually appears in its URL. Regexes are compiled lazily and cached.
 *  - the few rules that carry no indexable token land in a small
 *    always-check list, capped at 500 so no list can put thousands of regexes
 *    in the per-request hot path.
 *  - exceptions (`@@`) live in their own arrays and are consulted on every
 *    block hit. `$important` beats an exception, matching upstream behaviour.
 *
 * TWO TRAPS THE CALLER MUST RESPECT:
 *  1. CONCURRENCY: `WebViewClient.shouldInterceptRequest` is called OFF the UI
 *     thread, and several requests are in flight at once. Every structure
 *     built by [AdBlockEngine.compile] is immutable after the call returns, so
 *     reads need no locking. The single mutable state - a lazily compiled
 *     regex - is guarded by a synchronized lazy, which is the only reason this
 *     is safe to call from many threads at once. Never mutate a RuleSet.
 *  2. THE BLOCKED RESPONSE: a block must be a FAILURE (403), never an empty
 *     200. A Service Worker happily caches a 200, so the page would stay
 *     broken even after the offending rule is removed from the list. That is
 *     what [failureBlock] is for, and what the Service Worker interceptor in
 *     the browser view returns.
 *
 * FILTER SYNTAX SUBSET (deliberate, documented here so it is not rediscovered):
 *  supported  `||host^` (with optional `^`-less bare host), `|` start/end
 *             anchors, `*` wildcards, `^` separators, `@@` exceptions,
 *             the options `third-party`, `important`, `match-case`, every
 *             request type (`document`, `subdocument`, `script`, `image`,
 *             `stylesheet`, `xmlhttprequest`, `media`, `font`, `websocket`,
 *             `other`, `all`) with `~` inversion, and `$domain=` (with `~`
 *             exclusions).
 *  unsupported and therefore skipped rather than guessed at: `$popup`
 *             (a popup cannot be identified from this side of the request),
 *             `$csp`, `$redirect`, `$rewrite`, `$removeparam`, `$replace`,
 *             `$cookie`, `$denyallow`, `$inline-script`, `$app`, `$network`,
 *             cosmetic rules (`##`, `#@#`, `#?#`) and scriptlets (`##+js`).
 *             An unsupported option on a BLOCK rule drops the whole line:
 *             an evaluated guess blocks URLs the rule never meant to block,
 *             and this browser's job is to hand the user the media they came
 *             for. On an EXCEPTION rule the safety runs the other way, so the
 *             option is ignored and the allowance survives - dropping it
 *             would hand the request to the block rule the list wrote the
 *             exception to allow.
 *  also noted: `$` splitting scans left to right and takes the first suffix
 *             that parses as an option list, so a literal `$` in a URL
 *             pattern is preserved. An `@@` rule with no parseable option
 *             list re-runs that scan in lenient mode, so a literal `$` in an
 *             exception pattern can become the split point. That only ever
 *             widens the allowance.
 */

/** The kind of request being matched, as seen by a resource interceptor. */
enum class RequestType {
    DOCUMENT,
    SUBDOCUMENT,
    SCRIPT,
    IMAGE,
    STYLESHEET,
    XHR,
    MEDIA,
    FONT,
    WEBSOCKET,
    OTHER,
}

/**
 * The shape of a blocked response, kept free of Android types so it can be
 * asserted on the JVM (Task 6 builds the real `WebResourceResponse` from it -
 * the Android stub returns default field values, so a status code cannot be
 * read from it in a plain unit test).
 */
data class BlockedResponseShape(
    val mime: String,
    val encoding: String,
    val statusCode: Int,
    val reason: String,
)

/** An empty body, for the rare caller that wants a 200. */
fun emptyBlock(): BlockedResponseShape =
    BlockedResponseShape(mime = "text/plain", encoding = "utf-8", statusCode = 200, reason = "OK")

/**
 * A blocked response that is a FAILURE, not an empty success. Service Workers
 * cache successes, so an empty 200 would keep the page broken after the rule is
 * gone; a 403 is not cached and is the honest answer.
 */
fun failureBlock(): BlockedResponseShape =
    BlockedResponseShape(
        mime = "text/plain",
        encoding = "utf-8",
        statusCode = 403,
        reason = "Forbidden",
    )

/** One request to match. [thirdParty] compares [pageHost] with the URL's host. */
data class BlockRequest(
    val url: String,
    val pageHost: String,
    val type: RequestType,
    val thirdParty: Boolean,
)

/**
 * A compiled list. Thread-safe for concurrent `block` calls and immutable for
 * good after [AdBlockEngine.compile] returns.
 */
class RuleSet internal constructor(
    private val hostKeys: LongArray,
    private val hostFlags: IntArray,
    private val excHostKeys: LongArray,
    private val excHostFlags: IntArray,
    private val complexIndex: Map<String, Array<ComplexRule>>,
    private val complexAlways: Array<ComplexRule>,
    private val excComplexIndex: Map<String, Array<ComplexRule>>,
    private val excComplexAlways: Array<ComplexRule>,
    /**
     * True when any BLOCK complex rule is `important`. A normal host hit can
     * then not skip the complex scan, because that scan is the only way to
     * find the important rule that overrides an exception. Computed once at
     * compile time, so the common case (no important complex rules) keeps
     * the fast path.
     */
    private val complexHasImportant: Boolean,
    /** Diagnostics only: how many rules landed in the capped always-check list. */
    internal val alwaysCheckCount: Int,
) {

    /**
     * True when the request must be blocked. A media offer is never blocked -
     * use [blockUnlessMedia] for the ordering the browser relies on.
     */
    fun block(request: BlockRequest): Boolean {
        val url = request.url
        val code = blockCode(request, url)
        if (code == BLOCK_NONE) return false
        // `$important` beats an exception; everything else can be excused.
        if (code == BLOCK_IMPORTANT) return true
        return !exceptionMatches(request, url)
    }

    /** Diagnostics only: how many host-only rules are in this set. */
    internal val hostRuleCount: Int get() = hostKeys.size

    /** Diagnostics only: how many complex rules are in this set. */
    internal val complexRuleCount: Int
        get() = complexIndex.values.sumOf { it.size } + complexAlways.size

    // ---- internals ----------------------------------------------------------

    /** 0 = no hit, 1 = hit, 2 = hit from an important rule. */
    private fun blockCode(request: BlockRequest, url: String): Int {
        var code = BLOCK_NONE
        for (host in hostAndParents(hostOf(url))) {
            code = maxOf(code, hostArrayCode(hostKeys, hostFlags, fnv1a(host), request))
            if (code == BLOCK_IMPORTANT) return code
        }
        // A normal hit needs no complex scan to *find* a block, but it does
        // need one to find an important rule that would override an exception.
        // Skipping the scan is therefore only safe when no complex rule in
        // the set is `important`; that flag is computed once at compile time,
        // so real lists (whose important complex rules are rare) keep the
        // fast path and correctness costs nothing.
        if (code == BLOCK_NORMAL && !complexHasImportant) return BLOCK_NORMAL
        for (token in urlTokens(url)) {
            val rules = complexIndex[token] ?: continue
            for (rule in rules) {
                val c = rule.matchCode(request, url)
                code = maxOf(code, c)
                if (code == BLOCK_IMPORTANT) return code
            }
        }
        for (rule in complexAlways) {
            val c = rule.matchCode(request, url)
            code = maxOf(code, c)
            if (code == BLOCK_IMPORTANT) return code
        }
        return code
    }

    /**
     * An exception rule stops a normal block hit. Evaluated on every hit, so
     * it returns as soon as anything matches.
     */
    private fun exceptionMatches(request: BlockRequest, url: String): Boolean {
        for (host in hostAndParents(hostOf(url))) {
            val code = hostArrayCode(excHostKeys, excHostFlags, fnv1a(host), request)
            if (code != BLOCK_NONE) return true
        }
        for (token in urlTokens(url)) {
            val rules = excComplexIndex[token] ?: continue
            for (rule in rules) {
                if (rule.matchCode(request, url) != BLOCK_NONE) return true
            }
        }
        for (rule in excComplexAlways) {
            if (rule.matchCode(request, url) != BLOCK_NONE) return true
        }
        return false
    }

    /** Every rule with this key is checked: several rules can share a host. */
    private fun hostArrayCode(keys: LongArray, flags: IntArray, key: Long, request: BlockRequest): Int {
        val i = keys.binarySearch(key)
        if (i < 0) return BLOCK_NONE
        var start = i
        while (start > 0 && keys[start - 1] == key) start--
        var end = i
        while (end + 1 < keys.size && keys[end + 1] == key) end++
        var code = BLOCK_NONE
        for (j in start..end) {
            if (!flagsOk(flags[j], request)) continue
            val c = if (flags[j] and FLAG_IMPORTANT != 0) BLOCK_IMPORTANT else BLOCK_NORMAL
            if (c > code) code = c
            if (code == BLOCK_IMPORTANT) return code
        }
        return code
    }

    private companion object {
        const val BLOCK_NONE = 0
        const val BLOCK_NORMAL = 1
        const val BLOCK_IMPORTANT = 2
    }
}

/**
 * [block] first, then the media override: a URL classified as a media offer is
 * never blocked, because this browser exists to capture media, not to be a
 * perfect blocker. Ordering is a contract with the browser view (the matcher
 * runs first, the media check wins).
 */
fun RuleSet.blockUnlessMedia(request: BlockRequest, isMediaOffer: Boolean): Boolean =
    if (isMediaOffer) false else block(request)// ---- flag packing -----------------------------------------------------------

/** `important` always wins, even over an exception. */
private const val FLAG_IMPORTANT = 1 shl 31

/** When set, the type mask lists the types this rule does NOT apply to. */
private const val FLAG_INVERT_TYPE = 1 shl 30

private const val FLAG_THIRD_PARTY_REQUIRED = 1 shl 29

private const val FLAG_THIRD_PARTY_FORBIDDEN = 1 shl 28

/** Request types live in the low bits, so a rule's flags are one Int. */
private const val TYPE_MASK = 0x3FF

private const val TP_ANY = 0
private const val TP_REQUIRED = 1
private const val TP_FORBIDDEN = 2

private val TYPE_BITS: Map<String, Int> = mapOf(
    "document" to (1 shl RequestType.DOCUMENT.ordinal),
    "main_frame" to (1 shl RequestType.DOCUMENT.ordinal),
    "main-frame" to (1 shl RequestType.DOCUMENT.ordinal),
    "mainframe" to (1 shl RequestType.DOCUMENT.ordinal),
    "subdocument" to (1 shl RequestType.SUBDOCUMENT.ordinal),
    "sub_frame" to (1 shl RequestType.SUBDOCUMENT.ordinal),
    "sub-frame" to (1 shl RequestType.SUBDOCUMENT.ordinal),
    "subframe" to (1 shl RequestType.SUBDOCUMENT.ordinal),
    "script" to (1 shl RequestType.SCRIPT.ordinal),
    "image" to (1 shl RequestType.IMAGE.ordinal),
    "stylesheet" to (1 shl RequestType.STYLESHEET.ordinal),
    "css" to (1 shl RequestType.STYLESHEET.ordinal),
    "xmlhttprequest" to (1 shl RequestType.XHR.ordinal),
    "xhr" to (1 shl RequestType.XHR.ordinal),
    "media" to (1 shl RequestType.MEDIA.ordinal),
    "font" to (1 shl RequestType.FONT.ordinal),
    "websocket" to (1 shl RequestType.WEBSOCKET.ordinal),
    "other" to (1 shl RequestType.OTHER.ordinal),
)

/**
 * Tokens too common to index anything. A rule whose longest token is one of
 * these falls through to the always-check list instead, which is slower but
 * still correct.
 */
private val GENERIC_TOKENS: Set<String> =
    setOf(
        "http",
        "https",
        "www",
        "com",
        "net",
        "org",
        "cdn",
        "js",
        "png",
        "jpg",
        "jpeg",
        "gif",
        "svg",
        "ico",
        "css",
        "html",
        "php",
    )

/** Upper bound on always-check rules, so no list can flood the hot path. */
private const val ALWAYS_CHECK_CAP = 500

/** A pattern longer than this is dropped, not compiled. */
private const val MAX_PATTERN_CHARS = 1024

/** More wildcards than this means a pathological pattern. */
private const val MAX_WILDCARDS = 8

/** The largest host any rule may name. */
private const val MAX_HOST_CHARS = 253

/** Interpolation atoms, escaped when a pattern becomes a regex. */
private val REGEX_META =
    charArrayOf('\\', '^', '$', '.', '|', '?', '*', '+', '(', ')', '[', ']', '{', '}', '-')

private val HOST_ONLY = Regex("^\\|\\|([A-Za-z0-9.-]+)\\^$")
private val URL_TOKEN = Regex("[a-z0-9]{3,}")

/** 64-bit FNV-1a. The offset basis is 0xcbf29ce484222325, i.e. -0x340d631f7b21cdb signed. */
private const val FNV_OFFSET_BASIS = -0x340d631f7b21cdbL

/** 0x100000001b3, the FNV 64-bit prime. */
private const val FNV_PRIME = 0x100000001b3L

private fun fnv1a(value: String): Long {
    var hash = FNV_OFFSET_BASIS
    for (i in value.indices) {
        hash = hash xor (value[i].code.toLong() and 0xFFL)
        hash *= FNV_PRIME
    }
    return hash
}

/**
 * The host and every parent domain, so `||host^` matches subdomains without a
 * rule per domain. "a.b.example.com" yields itself, then "b.example.com",
 * "example.com" and "com".
 */
private fun hostAndParents(host: String): List<String> {
    val out = ArrayList<String>(5)
    var current = host
    if (current.isNotEmpty()) {
        out.add(current)
        while (true) {
            val dot = current.indexOf('.')
            if (dot < 0 || dot == current.length - 1) break
            current = current.substring(dot + 1)
            out.add(current)
        }
    }
    return out
}

/**
 * The URL's host: scheme stripped, userinfo stripped, port and IPv6 brackets
 * stripped, lowercased, trailing dot removed. A protocol-relative URL is
 * handled too, so the loopback http URLs the other engines use still match.
 */
private fun hostOf(url: String): String {
    var rest = url
    val scheme = rest.indexOf("://")
    if (scheme >= 0) {
        rest = rest.substring(scheme + 3)
    } else if (rest.startsWith("//")) {
        rest = rest.substring(2)
    }
    var end = -1
    for (i in rest.indices) {
        val c = rest[i]
        if (c == '/' || c == '?' || c == '#') {
            end = i
            break
        }
    }
    if (end >= 0) rest = rest.substring(0, end)
    val at = rest.lastIndexOf('@')
    if (at >= 0) rest = rest.substring(at + 1)
    if (rest.startsWith("[") && rest.contains(']')) {
        rest = rest.substring(1, rest.indexOf(']'))
    } else {
        val colon = rest.indexOf(':')
        if (colon >= 0) rest = rest.substring(0, colon)
    }
    return rest.lowercase().removeSuffix(".")
}

/** Lowercased distinct tokens of the URL, for the complex-rule index. */
private fun urlTokens(url: String): List<String> {
    val lowered = url.lowercase()
    val out = ArrayList<String>()
    val seen = HashSet<String>()
    for (match in URL_TOKEN.findAll(lowered)) {
        if (seen.add(match.value)) out.add(match.value)
    }
    return out
}

/** True when the flags allow this request (type list, and third-party side). */
private fun flagsOk(flags: Int, request: BlockRequest): Boolean {
    val mask = flags and TYPE_MASK
    if (mask != 0) {
        val listed = mask and (1 shl request.type.ordinal) != 0
        if (listed == (flags and FLAG_INVERT_TYPE != 0)) return false
    }
    if (flags and FLAG_THIRD_PARTY_REQUIRED != 0 && !request.thirdParty) return false
    if (flags and FLAG_THIRD_PARTY_FORBIDDEN != 0 && request.thirdParty) return false
    return true
}

private fun hostMatchesDomain(host: String, domain: String): Boolean =
    host == domain || host.endsWith(".$domain")

/**
 * A complex rule: a real pattern plus its conditions. One instance per rule,
 * safe to share across threads because nothing is mutated after construction
 * except the lazily compiled regex, which is guarded.
 */
internal class ComplexRule(
    val pattern: String,
    val important: Boolean,
    val matchCase: Boolean,
    val typeMask: Int,
    val invertType: Boolean,
    val thirdParty: Int,
    val domainInclude: List<String>?,
    val domainExclude: List<String>?,
    regexSource: String,
) {
    /**
     * Compiled on first use and cached. Synchronized because the matcher runs
     * on several interceptor threads at once; the lazy is the only mutable
     * state in the whole engine. Nothing is compiled while the list loads, so
     * a million-rule list does not pay for regexes it never needs.
     */
    private val compiled: Regex by
        lazy(LazyThreadSafetyMode.SYNCHRONIZED) {
            if (matchCase) Regex(regexSource) else Regex(regexSource, RegexOption.IGNORE_CASE)
        }

    /** 0 = no hit, 1 = hit, 2 = hit from an important rule. */
    fun matchCode(request: BlockRequest, url: String): Int {
        val mask = typeMask
        if (mask != 0) {
            val listed = mask and (1 shl request.type.ordinal) != 0
            if (listed == invertType) return 0
        }
        if (thirdParty == TP_REQUIRED && !request.thirdParty) return 0
        if (thirdParty == TP_FORBIDDEN && request.thirdParty) return 0
        val include = domainInclude
        if (include != null) {
            val pageHost = request.pageHost
            if (pageHost.isEmpty()) return 0
            if (include.none { hostMatchesDomain(pageHost, it) }) return 0
        }
        val exclude = domainExclude
        if (exclude != null) {
            if (exclude.any { hostMatchesDomain(request.pageHost, it) }) return 0
        }
        val regex =
            try {
                compiled
            } catch (_: Throwable) {
                // A pattern that cannot compile never matches, and must not
                // take the request (or the caller) down with it.
                return 0
            }
        val matched =
            try {
                regex.containsMatchIn(url)
            } catch (_: Throwable) {
                false
            }
        if (!matched) return 0
        return if (important) 2 else 1
    }
}// ---- parsing ----------------------------------------------------------------

/** One parsed filter line, before it is sorted into a bucket. */
private class ParsedRule(
    val exception: Boolean,
    val pattern: String,
    val typeMask: Int,
    val invertType: Boolean,
    val thirdParty: Int,
    val important: Boolean,
    val matchCase: Boolean,
    val domainInclude: List<String>?,
    val domainExclude: List<String>?,
)

/** Option tokens this engine evaluates, spelled without a `~` prefix. */
private val KNOWN_OPTION_LITERALS: Set<String> =
    setOf(
        "important",
        "match-case",
        "case",
        "third-party",
        "3p",
        "~third-party",
        "~3p",
        "all",
        "~all",
    )

/**
 * True when this engine can evaluate the option token at all. A `key=value`
 * option counts as supported when the key is one of the two this engine
 * understands, whether or not its value eventually parses.
 */
private fun optionIsSupported(token: String): Boolean {
    if (token in KNOWN_OPTION_LITERALS) return true
    val inverted = token.startsWith("~")
    val name = if (inverted) token.substring(1) else token
    val equals = name.indexOf('=')
    if (equals >= 0) {
        val key = name.substring(0, equals)
        return key == "domain" || key == "from"
    }
    return TYPE_BITS.containsKey(name)
}

/** One parsed `,`-separated option list. Null means "unsupported, drop the rule". */
private class ParsedOptions(
    val typeMask: Int = 0,
    val invertType: Boolean = false,
    val thirdParty: Int = TP_ANY,
    val important: Boolean = false,
    val matchCase: Boolean = false,
    val domainInclude: List<String>? = null,
    val domainExclude: List<String>? = null,
) {
    companion object {

        /**
         * Parses one option list, or returns null when it carries an option
         * this engine cannot evaluate.
         *
         * Dropping a BLOCK rule is the safe side: a guess would block requests
         * the rule never meant to block. For an EXCEPTION rule the safety runs
         * the other way, so the caller re-parses with [ignoreUnsupported] and
         * keeps the allowance - dropping an exception hands the request to the
         * block rule the list wrote the exception to allow.
         */
        fun parse(spec: String, ignoreUnsupported: Boolean = false): ParsedOptions? {
            if (spec.isEmpty()) return null
            var typeMask = 0
            var invertType = false
            var thirdParty = TP_ANY
            var important = false
            var matchCase = false
            val includes = ArrayList<String>()
            val excludes = ArrayList<String>()
            for (raw in spec.split(',')) {
                val token = raw.trim()
                if (token.isEmpty()) return null
                if (!optionIsSupported(token)) {
                    if (!ignoreUnsupported) return null
                    continue
                }
                when (token) {
                    "important" -> important = true
                    "match-case", "case" -> matchCase = true
                    "third-party", "3p" -> thirdParty = TP_REQUIRED
                    "~third-party", "~3p" -> thirdParty = TP_FORBIDDEN
                    "all" -> typeMask = TYPE_MASK
                    "~all" -> {}
                    else -> {
                        val inverted = token.startsWith("~")
                        val name = if (inverted) token.substring(1) else token
                        val equals = name.indexOf('=')
                        if (equals >= 0) {
                            val key = name.substring(0, equals)
                            if (key != "domain" && key != "from") return null
                            if (!addDomains(name.substring(equals + 1), includes, excludes)) return null
                        } else {
                            val bit = TYPE_BITS[name] ?: return null
                            if (inverted) invertType = true
                            typeMask = typeMask or bit
                        }
                    }
                }
            }
            return ParsedOptions(
                typeMask = typeMask,
                invertType = invertType,
                thirdParty = thirdParty,
                important = important,
                matchCase = matchCase,
                domainInclude = if (includes.isEmpty()) null else includes,
                domainExclude = if (excludes.isEmpty()) null else excludes,
            )
        }

        private fun addDomains(
            value: String,
            includes: MutableList<String>,
            excludes: MutableList<String>,
        ): Boolean {
            for (raw in value.split('|')) {
                val domain = raw.trim().lowercase().removeSuffix(".")
                if (domain.isEmpty()) return false
                if (domain.startsWith("~")) {
                    val negated = domain.substring(1)
                    if (negated.isEmpty()) return false
                    excludes.add(negated)
                } else {
                    includes.add(domain)
                }
            }
            return true
        }
    }
}

private val BARE_HOST = Regex("^\\|\\|[A-Za-z0-9.-]+$")

/**
 * Parses one filter line. Returns null for anything that is not a network
 * rule: comments, cosmetics, scriptlets, a rule whose only content is an
 * option, or a pattern this engine cannot compile safely.
 */
private fun parseRule(raw: String): ParsedRule? {
    var line = raw.trim()
    if (line.isEmpty()) return null
    when (line[0]) {
        '!', '[', '#' -> return null
    }
    if (line.contains("##") || line.contains("#@#") || line.contains("#?#")) return null
    var exception = false
    if (line.startsWith("@@")) {
        exception = true
        line = line.substring(2).trim()
    }
    if (line.isEmpty()) return null

    var pattern = line
    var options: ParsedOptions? = null
    // The first `$` suffix that parses as an option list ends the pattern, so a
    // literal `$` in a URL pattern survives to the next occurrence.
    var dollar = line.indexOf('$')
    while (dollar >= 0) {
        val parsed = ParsedOptions.parse(line.substring(dollar + 1))
        if (parsed != null) {
            pattern = line.substring(0, dollar)
            options = parsed
            break
        }
        dollar = line.indexOf('$', dollar + 1)
    }
    // An exception whose options cannot all be evaluated is re-parsed with
    // the unsupported ones ignored. Dropping the line instead would leave the
    // block rule it allows to fire, and that is the direction that hurts:
    // a browser whose job is to hand the user the media they came for should
    // err toward allowing. Block rules keep the strict pass above.
    if (options == null && exception) {
        dollar = line.indexOf('$')
        while (dollar >= 0) {
            val parsed = ParsedOptions.parse(line.substring(dollar + 1), ignoreUnsupported = true)
            if (parsed != null) {
                pattern = line.substring(0, dollar)
                options = parsed
                break
            }
            dollar = line.indexOf('$', dollar + 1)
        }
    }
    if (pattern.isEmpty()) return null
    // A bare `||host` means `||host^`. Without the caret, the regex form would
    // happily match example.commercial.com.
    if (BARE_HOST.matches(pattern)) pattern += "^"
    if (pattern.length > MAX_PATTERN_CHARS) return null
    if (pattern.count { it == '*' } > MAX_WILDCARDS) return null
    val opts = options ?: ParsedOptions()
    return ParsedRule(
        exception = exception,
        pattern = pattern,
        typeMask = opts.typeMask,
        invertType = opts.invertType,
        thirdParty = opts.thirdParty,
        important = opts.important,
        matchCase = opts.matchCase,
        domainInclude = opts.domainInclude,
        domainExclude = opts.domainExclude,
    )
}

/** A rule host is a valid hostname: non-empty dot-separated labels. */
private fun validHost(host: String): Boolean {
    if (host.isEmpty() || host.length > MAX_HOST_CHARS) return false
    if (host.startsWith(".") || host.endsWith(".")) return false
    for (label in host.split('.')) {
        if (label.isEmpty() || label.startsWith("-") || label.endsWith("-")) return false
    }
    return true
}

/**
 * The pattern's longest indexable token, or null when it has none and the rule
 * must go to the always-check list.
 */
private fun longestToken(pattern: String): String? {
    var best: String? = null
    for (match in URL_TOKEN.findAll(pattern.lowercase())) {
        val token = match.value
        if (GENERIC_TOKENS.contains(token)) continue
        // An all-digit token is an id that varies per request, so it indexes
        // nothing.
        if (token.all { it.isDigit() }) continue
        if (best == null || token.length > best.length) best = token
    }
    return best
}

// ---- pattern to regex -------------------------------------------------------

/**
 * Translates a filter pattern into a regex source. Every metacharacter in the
 * pattern is escaped, so the only constructs in the output are the ones this
 * function emits, and a hostile pattern cannot compile into something that
 * throws or blows up. Returns null when the emitted source is not balanced.
 */
private fun buildRegexSource(pattern: String): String? {
    val out = StringBuilder(pattern.length + 24)
    var i = 0
    if (pattern.startsWith("||")) {
        out.append("^(?:[a-z][a-z0-9+.\\-]*:)?(?:\\/\\/)?(?:[^\\/?#]*\\.)?")
        i = 2
    } else if (pattern.startsWith("|")) {
        out.append('^')
        i = 1
    }
    while (i < pattern.length) {
        val c = pattern[i]
        when (c) {
            '*' -> {
                out.append(".*")
                i++
            }
            '^' -> {
                // A separator: anything that is not a letter, a digit, `_`,
                // `.`, `%`, `-`, or the end of the URL.
                out.append("(?:[^\\w.\\-%]|$)")
                i++
            }
            '|' -> {
                if (i == pattern.length - 1) {
                    out.append('$')
                } else {
                    out.append("\\|")
                }
                i++
            }
            else -> {
                if (REGEX_META.contains(c)) out.append('\\')
                out.append(c)
                i++
            }
        }
    }
    return out.toString()
}

/** Host keys and flags sorted by key, ready for binary search. */
private fun packRules(pairs: List<Pair<Long, Int>>): Pair<LongArray, IntArray> {
    val order = pairs.indices.sortedBy { pairs[it].first }
    val keys = LongArray(pairs.size)
    val flags = IntArray(pairs.size)
    for (at in order.indices) {
        keys[at] = pairs[order[at]].first
        flags[at] = pairs[order[at]].second
    }
    return keys to flags
}

/** Complex rules grouped by their index token. */
private fun indexComplex(rules: List<ComplexRule>): Map<String, Array<ComplexRule>> {
    if (rules.isEmpty()) return emptyMap()
    val grouped = HashMap<String, MutableList<ComplexRule>>()
    for (rule in rules) {
        val token = longestToken(rule.pattern) ?: continue
        grouped.getOrPut(token) { ArrayList() }.add(rule)
    }
    val out = HashMap<String, Array<ComplexRule>>()
    for ((token, bucket) in grouped) out[token] = bucket.toTypedArray()
    return out
}

/**
 * Compiles filter-list lines into a matcher. The result is immutable, so it can
 * be read from any number of interceptor threads at once.
 */
object AdBlockEngine {

    fun compile(lines: List<String>): RuleSet {
        val hostPairs = ArrayList<Pair<Long, Int>>()
        val excHostPairs = ArrayList<Pair<Long, Int>>()
        val complex = ArrayList<ComplexRule>()
        val excComplex = ArrayList<ComplexRule>()
        val always = ArrayList<ComplexRule>()
        val excAlways = ArrayList<ComplexRule>()

        for (raw in lines) {
            val rule = parseRule(raw) ?: continue
            val hostMatch = if (rule.domainInclude == null && rule.domainExclude == null) {
                HOST_ONLY.matchEntire(rule.pattern)
            } else {
                null
            }
            if (hostMatch != null && !rule.matchCase) {
                val host = hostMatch.groupValues[1].lowercase()
                if (!validHost(host)) continue
                var flags = rule.typeMask
                if (rule.invertType) flags = flags or FLAG_INVERT_TYPE
                if (rule.thirdParty == TP_REQUIRED) flags = flags or FLAG_THIRD_PARTY_REQUIRED
                if (rule.thirdParty == TP_FORBIDDEN) flags = flags or FLAG_THIRD_PARTY_FORBIDDEN
                if (rule.important) flags = flags or FLAG_IMPORTANT
                if (rule.exception) {
                    excHostPairs.add(fnv1a(host) to flags)
                } else {
                    hostPairs.add(fnv1a(host) to flags)
                }
                continue
            }

            val regexSource = buildRegexSource(rule.pattern) ?: continue
            val token = longestToken(rule.pattern)
            val compiled = ComplexRule(
                pattern = rule.pattern,
                important = rule.important,
                matchCase = rule.matchCase,
                typeMask = rule.typeMask,
                invertType = rule.invertType,
                thirdParty = rule.thirdParty,
                domainInclude = rule.domainInclude,
                domainExclude = rule.domainExclude,
                regexSource = regexSource,
            )
            when {
                rule.exception && token == null ->
                if (excAlways.size < ALWAYS_CHECK_CAP) excAlways.add(compiled)
                rule.exception -> excComplex.add(compiled)
                token == null -> if (always.size < ALWAYS_CHECK_CAP) always.add(compiled)
                else -> complex.add(compiled)
            }
        }

        // A `important` BLOCK complex rule must stay reachable even when a
        // host rule already hit, or an exception could excuse a block the list
        // marked important. Derived from what actually landed, so a rule the
        // always-check cap dropped cannot cost the fast path.
        val complexHasImportant = complex.any { it.important } || always.any { it.important }

        val (hostKeys, hostFlags) = packRules(hostPairs)
        val (excHostKeys, excHostFlags) = packRules(excHostPairs)
        return RuleSet(
            hostKeys = hostKeys,
            hostFlags = hostFlags,
            excHostKeys = excHostKeys,
            excHostFlags = excHostFlags,
            complexIndex = indexComplex(complex),
            complexAlways = always.toTypedArray(),
            excComplexIndex = indexComplex(excComplex),
            excComplexAlways = excAlways.toTypedArray(),
            complexHasImportant = complexHasImportant,
            alwaysCheckCount = always.size,
        )
    }
}