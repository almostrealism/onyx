#!/usr/bin/env python3
"""Write Onyx's Sparkle appcast: one item, the release being published.

release.sh runs this and attaches the result to the GitHub release as
appcast.xml; the app's SUFeedURL is the LATEST release's copy, so the
feed always names exactly the newest version (docs/auto-update.md).

Sparkle compares sparkle:version against the installed CFBundleVersion,
which package.sh sets to the commit count, so it only ever goes up. The
release notes travel as Markdown, which Sparkle renders.
"""
import argparse
import email.utils
import sys
from xml.sax.saxutils import escape, quoteattr


def main(argv=None):
    p = argparse.ArgumentParser()
    p.add_argument("--version", required=True, help="CFBundleShortVersionString, e.g. 0.24")
    p.add_argument("--build", required=True, help="CFBundleVersion of the app in the DMG")
    p.add_argument("--min-os", required=True, help="LSMinimumSystemVersion")
    p.add_argument("--url", required=True, help="the DMG's download URL")
    p.add_argument("--length", required=True, type=int)
    p.add_argument("--signature", required=True, help="EdDSA signature from sign_update")
    p.add_argument("--notes", help="a Markdown release-notes file")
    p.add_argument("--release-page", help="the GitHub release page")
    p.add_argument("--date", help="RFC 2822 date; default now")
    a = p.parse_args(argv)

    if not a.build.isdigit():
        sys.exit(f"build {a.build!r} isn't a number; Sparkle would compare it wrongly")
    if a.length <= 0:
        sys.exit("the DMG is empty")

    notes = ""
    if a.notes:
        with open(a.notes, encoding="utf-8") as f:
            # CDATA can hold anything but its own terminator.
            notes = f.read().replace("]]>", "]]]]><![CDATA[>")

    date = a.date or email.utils.formatdate(usegmt=True)
    item = [
        "    <item>",
        f"      <title>Onyx {escape(a.version)}</title>",
        f"      <pubDate>{escape(date)}</pubDate>",
        f"      <sparkle:version>{escape(a.build)}</sparkle:version>",
        f"      <sparkle:shortVersionString>{escape(a.version)}</sparkle:shortVersionString>",
        f"      <sparkle:minimumSystemVersion>{escape(a.min_os)}</sparkle:minimumSystemVersion>",
    ]
    if a.release_page:
        item.append(f"      <link>{escape(a.release_page)}</link>")
    if notes:
        item.append(f'      <description sparkle:format="markdown"><![CDATA[{notes}]]></description>')
    item += [
        f"      <enclosure url={quoteattr(a.url)} length=\"{a.length}\""
        f" type=\"application/octet-stream\" sparkle:edSignature={quoteattr(a.signature)}/>",
        "    </item>",
    ]
    print('<?xml version="1.0" encoding="utf-8"?>')
    print('<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">')
    print("  <channel>")
    print("    <title>Onyx</title>")
    print("\n".join(item))
    print("  </channel>")
    print("</rss>")


if __name__ == "__main__":
    main()
