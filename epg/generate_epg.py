#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Compact EPG (epg.json) generator for the Roku IPTV player.

- Streams a public XMLTV feed (epg.it999.ru).
- Matches channels from channels.txt (playlist names, no token) against XMLTV
  channels by normalized name (no tvg-id).
- Cuts a now-2h .. now+36h programme window and writes epg.json keyed by the
  EXACT channel names from channels.txt (the Roku app needs no normalization —
  a plain epg[name] lookup).

epg.json format:
{
  "generated": <utc epoch>,
  "count": <number of channels with EPG>,
  "epg": { "<channel name>": [ {"s": startEpoch, "e": stopEpoch, "t": "Title"}, ... ], ... }
}
"""
import gzip
import io
import json
import os
import re
import sys
import time
import urllib.request
from datetime import datetime, timezone

from defusedxml.ElementTree import iterparse as safe_iterparse

XMLTV_URL = "http://epg.it999.ru/epg.xml.gz"
WINDOW_BEHIND = 2 * 3600     # 2 hours back
WINDOW_AHEAD = 36 * 3600     # 36 hours ahead (scheduled runs are hours late; see epg/README.md)
HTTP_TIMEOUT = 180
# The source is reachable only over plain HTTP (its HTTPS cert is expired and 301s to
# http://epg.one). EPG is integrity-not-confidentiality data and the XML below is parsed
# defensively (defusedxml + a decompressed-size cap), so plain HTTP is accepted here.
MAX_DECOMPRESSED = 2 * 1024 * 1024 * 1024   # 2 GiB cap — guards against a gzip bomb

# Refuse to publish a degenerate guide. If the upstream feed changes shape, or
# channels.txt drifts away from the XMLTV display-names, matching collapses and this
# script would otherwise write {"count":0,"epg":{}}, exit 0, and let the Action publish
# it over the last good file. A ratio rather than an absolute floor: channels.txt has
# already changed size once (1052 -> 844 in TASK-15) and an absolute number silently
# becomes wrong when it does. Observed healthy rate is ~508/844 (~60%), so 40% leaves
# room for normal upstream churn while still catching a matcher collapse.
# Override with EPG_MIN_CHANNELS=<n> to test the guard or to handle a smaller list.
MIN_MATCH_RATIO = 0.40

# Output bounds. The feed is third-party data fetched over plain HTTP and the file it
# produces is downloaded and parsed on a television, so every dimension of it is capped
# here rather than trusted. The healthy file is about 1.8 MB at the 36 h window (measured
# 2026-12-04); the workflow refuses to publish anything over 3,000,000 bytes as a last line
# of defence if one of these breaks.
MAX_TITLE_CHARS = 120          # characters, not bytes (a Cyrillic title is 2 bytes a letter)
MAX_PROGRAMMES_PER_CHANNEL = 300  # the earliest 300 inside the 38 h window are kept; measured 2026-12-04: only 5 of 513 channels exceed it
MAX_PROGRAMME_SPAN = 24 * 3600   # a programme longer than a day is a feed error

# Counters for the bounds above, printed at the end of a run so a rule that suddenly drops
# thousands of records is visible instead of silent.
BOUND_DROPS = {"bad_span": 0, "title_truncated": 0, "over_cap": 0}


class _LimitedReader:
    """Wrap a stream and abort if it yields more than `limit` bytes (decompression-bomb guard)."""
    def __init__(self, fp, limit):
        self._fp = fp
        self._limit = limit
        self._seen = 0

    def read(self, size=-1):
        chunk = self._fp.read(size)
        self._seen += len(chunk)
        if self._seen > self._limit:
            raise ValueError("XMLTV stream exceeds the %d-byte decompression cap" % self._limit)
        return chunk

    def close(self):
        return self._fp.close()


_QUALITY_RE = re.compile(r'\b(fhd|uhd|hd|sd|4k)\b')
_SHIFT_RE = re.compile(r'\+\d+')
# Keep digits, Latin and Cyrillic letters, including the four Ukrainian ones. The class
# below is a FUNCTIONAL matching literal, not prose -- it must stay in Cyrillic.
_KEEP_RE = re.compile(r'[^0-9a-zа-яёіїєґ]')


def norm(s):
    """Normalize a name for matching (used only inside the generator)."""
    if not s:
        return ""
    s = s.lower()
    s = _SHIFT_RE.sub('', s)
    s = _QUALITY_RE.sub('', s)
    s = _KEEP_RE.sub('', s)
    return s


# The Roku default font has no glyph for most symbols, and an unmapped character is
# drawn as an empty box. The upstream feed prefixes live broadcasts with U+22D7 "greater
# than with dot" and sprinkles U+25B6, emoji variation selectors and the odd Hangul
# syllable through titles, all of which reach the TV as boxes -- visible on Eurosport 1
# HD as an empty box in front of the programme title.
#
# A whitelist, not a blacklist: keep only what is known to render (Latin, Cyrillic,
# digits, ASCII punctuation, and the handful of typographic characters confirmed on a
# real screenshot), and drop the rest. A rare glyph lost is better than a box shown, and
# a blacklist would need extending every time the feed invents a new marker.
_RENDERABLE_EXTRA = set(
    "—"   # em dash        - confirmed rendering in "CHANNELS - Favorites"
    "–"   # en dash
    "…"   # ellipsis       - confirmed in truncated card titles
    "«»"  # guillemets - confirmed rendering in a card title on the device
    "★"   # star           - confirmed in the rail
    "°"   # degree
    "ёЁ"                    # yo
    "іїєґІЇЄҐ"  # Ukrainian i yi ye g
)
_TITLE_MAP = {
    "№": "No ",   # numero sign
    "’": "'", "‘": "'",
    "“": '"', "”": '"', "„": '"',
    " ": " ",     # nbsp
}


def truncate_title(t, limit=MAX_TITLE_CHARS):
    """Cut a title to `limit` characters (counted in characters, never bytes)."""
    if len(t) <= limit:
        return t
    BOUND_DROPS["title_truncated"] += 1
    return t[:limit].rstrip()


def span_ok(s, e):
    """A programme must end after it starts and last at most MAX_PROGRAMME_SPAN seconds."""
    if e <= s or e - s > MAX_PROGRAMME_SPAN:
        BOUND_DROPS["bad_span"] += 1
        return False
    return True


def cap_programmes(epg, limit=MAX_PROGRAMMES_PER_CHANNEL):
    """Sort each channel by start time and keep the earliest `limit` programmes."""
    for nm in epg:
        epg[nm].sort(key=lambda p: p["s"])
        if len(epg[nm]) > limit:
            BOUND_DROPS["over_cap"] += len(epg[nm]) - limit
            del epg[nm][limit:]


def clean_title(s):
    """Strip characters the Roku font cannot draw. Returns (text, was_changed)."""
    out = []
    for ch in s:
        if ch in _TITLE_MAP:
            out.append(_TITLE_MAP[ch])
            continue
        o = ord(ch)
        if o == 0x20 or (0x21 <= o <= 0x7E):        # ASCII printable
            out.append(ch)
        elif 0x0410 <= o <= 0x044F:                 # Cyrillic А-я
            out.append(ch)
        elif ch in _RENDERABLE_EXTRA:
            out.append(ch)
        # anything else is dropped
    cleaned = " ".join("".join(out).split())
    return cleaned, cleaned != s


# Why a dict and not three module-level ints: a dict is mutable, so the counters can be
# incremented from inside the function without a `global` declaration, and a test can
# reset them by assigning fresh values.
PARSE_FAILURES = {"absent": 0, "malformed": 0, "exception": 0}


def parse_xmltv_time(t):
    """'20260716120000 +0300' -> utc epoch (int), or None if it cannot be parsed.

    Never raises. One bad timestamp in a 46 MB feed used to abort the entire run, and an
    aborted run publishes nothing -- which after ~36 hours is a blank guide on the TV,
    the July 2026 outage. A dropped programme is strictly better than a dropped guide.

    The three failure kinds are counted separately because they mean different things:
    an absent attribute is upstream sloppiness, a short value is a format change, and an
    exception is a value shaped right but not parseable. Counting them together would
    hide a format change behind ordinary noise.
    """
    if t is None or not t.strip():
        PARSE_FAILURES["absent"] += 1
        return None
    t = t.strip()
    if len(t) < 14:
        PARSE_FAILURES["malformed"] += 1
        return None
    try:
        dt = datetime.strptime(t[:14], "%Y%m%d%H%M%S")
        epoch = int(dt.replace(tzinfo=timezone.utc).timestamp())
        # apply the timezone offset if present ('+0300' / '-0500')
        rest = t[14:].strip()
        if len(rest) >= 5 and rest[0] in '+-':
            sign = 1 if rest[0] == '+' else -1
            off = int(rest[1:3]) * 3600 + int(rest[3:5]) * 60
            epoch -= sign * off
        return epoch
    except (ValueError, TypeError):
        PARSE_FAILURES["exception"] += 1
        return None


def main(base_dir=None):
    # base_dir exists so a test can run the whole pipeline against a temporary folder
    # instead of the real channels.txt / epg.json next to this file.
    here = base_dir or os.path.dirname(os.path.abspath(__file__))
    ch_path = os.path.join(here, "channels.txt")
    out_path = os.path.join(here, "epg.json")

    names = [ln.strip() for ln in open(ch_path, encoding="utf-8") if ln.strip()]
    # normalized name -> exact playlist name (first match wins)
    norm_to_name = {}
    for nm in names:
        key = norm(nm)
        if key and key not in norm_to_name:
            norm_to_name[key] = nm

    now = int(time.time())
    lo, hi = now - WINDOW_BEHIND, now + WINDOW_AHEAD

    print("Downloading %s ..." % XMLTV_URL)
    req = urllib.request.Request(XMLTV_URL, headers={"User-Agent": "epg-gen/1.0"})
    resp = urllib.request.urlopen(req, timeout=HTTP_TIMEOUT)
    gz = _LimitedReader(gzip.GzipFile(fileobj=resp), MAX_DECOMPRESSED)

    chan_to_name = {}   # xmltv channel id -> exact channel name
    name_has_cid = set()  # names that already picked one feed (so +2/+4 feeds don't merge)
    epg = {}
    n_prog = 0
    n_cleaned = 0

    ctx = safe_iterparse(gz, events=("end",))
    for ev, el in ctx:
        tag = el.tag
        if tag == "channel":
            cid = el.get("id")
            for dn in el.findall("display-name"):
                key = norm(dn.text or "")
                if key in norm_to_name:
                    nm = norm_to_name[key]
                    # keep only the FIRST feed per channel (first in XMLTV order)
                    if nm not in name_has_cid:
                        chan_to_name[cid] = nm
                        name_has_cid.add(nm)
                    break
            el.clear()
        elif tag == "programme":
            cid = el.get("channel")
            nm = chan_to_name.get(cid)
            if nm is not None:
                s = parse_xmltv_time(el.get("start"))
                e = parse_xmltv_time(el.get("stop"))
                if (s is not None and e is not None and span_ok(s, e)
                        and e >= lo and s <= hi):
                    title_el = el.find("title")
                    title = (title_el.text if title_el is not None else "") or ""
                    title, changed = clean_title(title)
                    if changed:
                        n_cleaned += 1
                    title = truncate_title(title)
                    epg.setdefault(nm, []).append({"s": s, "e": e, "t": title})
                    n_prog += 1
            el.clear()

    cap_programmes(epg)

    # Report BEFORE the floor check, so a REFUSED run still explains itself. Previously a
    # refusal printed only the refusal, and the timestamp counters are exactly what
    # distinguishes "channels.txt drifted" from "the feed changed its date format" --
    # the two produce the same collapsed channel count.
    n_failed = sum(PARSE_FAILURES.values())
    print("Matched channels with EPG: %d / %d" % (len(epg), len(names)))
    print("Programmes in window: %d" % n_prog)
    print("Titles cleaned of unrenderable characters: %d" % n_cleaned)
    print("Dropped for a bad span (end <= start, or longer than %d s): %d"
          % (MAX_PROGRAMME_SPAN, BOUND_DROPS["bad_span"]))
    print("Titles truncated to %d characters: %d" % (MAX_TITLE_CHARS, BOUND_DROPS["title_truncated"]))
    print("Dropped over the %d-per-channel cap: %d"
          % (MAX_PROGRAMMES_PER_CHANNEL, BOUND_DROPS["over_cap"]))
    print("Failed timestamp parses: %d (absent %d, malformed %d, exception %d)"
          % (n_failed, PARSE_FAILURES["absent"], PARSE_FAILURES["malformed"],
             PARSE_FAILURES["exception"]))
    if n_failed:
        # Counts PARSE CALLS, not programmes: parse_xmltv_time runs twice per programme
        # (start and stop), so one bad record can add two. Only matched channels are
        # parsed at all, so failures on channels we do not carry are invisible here.
        print("  (these are parse calls, two per programme; only matched channels are parsed)")

    # Deliberately NO second exit condition on the failure count. A whole-feed format
    # change makes every timestamp fail, every channel drop out, and the floor below
    # fires on its own. A threshold tuned above that would only ever fire on noise: one
    # single channel carries up to 3.6% of all programmes, so any percentage small
    # enough to be meaningful is smaller than one channel.
    #
    # The exposure this leaves, stated plainly rather than discovered later: the floor is
    # a ratio of channels, so roughly a third of the working guide can go dark and the
    # run still publishes and exits 0. The counters above are the only warning of that.
    #
    # Check BEFORE writing, so a rejected run leaves no partial epg.json on disk for
    # the publish step to pick up. A non-zero exit aborts the workflow job before its
    # publish step, so the last good file on the epg-data branch survives untouched.
    override = os.environ.get("EPG_MIN_CHANNELS")
    floor = int(override) if override else int(MIN_MATCH_RATIO * len(names))
    if len(epg) < floor:
        sys.stderr.write(
            "REFUSING to write epg.json: matched %d channels, need at least %d "
            "(%d names in channels.txt, %d programmes in window).\n"
            % (len(epg), floor, len(names), n_prog))
        sys.stderr.write(
            "This usually means the upstream feed changed or channels.txt drifted. "
            "The previously published epg.json is left in place.\n")
        sys.exit(1)

    out = {"generated": now, "count": len(epg), "epg": epg}
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))

    size = os.path.getsize(out_path)
    print("epg.json size: %.2f MB" % (size / 1024.0 / 1024.0))


if __name__ == "__main__":
    main()
