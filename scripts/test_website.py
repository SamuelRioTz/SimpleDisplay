#!/usr/bin/env python3
"""Checks the generated website. Usage: python3 scripts/test_website.py"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ElementTree
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "website"
BASE_URL = "https://simpledisplay.app"
TRANSLATED = ("es", "de")
SITEMAP = "{http://www.sitemaps.org/schemas/sitemap/0.9}"
STAYS_ON = {
    "en": "Keep at least one display on, real or virtual.",
    "es": "Deja al menos una pantalla encendida, real o virtual.",
    "de": "Lass mindestens einen Bildschirm an, ob echt oder virtuell.",
}
ANY_DISPLAY = re.compile(
    r"any (Mac )?display|cualquier (pantalla|monitor)|(jede|beliebige)[mnrs]? (Mac-)?(Bildschirm|Display)",
    re.IGNORECASE)


class PageParser(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.lang = None
        self.title = ""
        self.description = None
        self.canonicals = []
        self.alternates = {}
        self.links = []
        self.ids = set()
        self._in_title = False
        self.feed(path.read_text(encoding="utf-8"))

    def handle_starttag(self, tag, attributes):
        attributes = dict(attributes)
        if "id" in attributes:
            self.ids.add(attributes["id"])
        if tag == "html":
            self.lang = attributes.get("lang")
        elif tag == "title":
            self._in_title = True
        elif tag == "meta" and attributes.get("name") == "description":
            self.description = attributes.get("content")
        if tag == "link" and attributes.get("rel") == "canonical":
            self.canonicals.append(attributes["href"])
        elif tag == "link" and attributes.get("rel") == "alternate":
            self.alternates[attributes["hreflang"]] = attributes["href"]
        else:
            self.links += [attributes[name] for name in ("href", "src") if name in attributes]

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False

    def handle_data(self, data):
        if self._in_title:
            self.title += data


def url_of(path):
    return "/" + path.relative_to(SITE).as_posix().removesuffix("index.html")


def file_of(url_path):
    target = SITE / unquote(url_path).lstrip("/")
    return target / "index.html" if url_path.endswith("/") else target


def generated_files(site):
    return {path.relative_to(site).as_posix(): path.read_bytes()
            for path in [*site.rglob("*.html"), *site.glob("sitemap.xml")]}


class SiteCopy:
    """The build inputs in a temporary directory, so a build never touches the repo."""

    def __init__(self, test):
        directory = tempfile.TemporaryDirectory()
        test.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        shutil.copytree(ROOT / "website-src", self.root / "website-src")
        shutil.copytree(SITE / "l10n", self.root / "website" / "l10n")
        (self.root / "scripts").mkdir()
        shutil.copy(ROOT / "scripts" / "build-website.py", self.root / "scripts")

    def build(self):
        return subprocess.run(
            [sys.executable, "-B", str(self.root / "scripts" / "build-website.py")],
            cwd=tempfile.gettempdir(), capture_output=True, text=True)

    def edit_texts(self, language, edit):
        path = self.root / "website" / "l10n" / f"{language}.json"
        texts = json.loads(path.read_text(encoding="utf-8"))
        edit(texts)
        path.write_text(json.dumps(texts), encoding="utf-8")


class BuildTest(unittest.TestCase):
    def test_fresh_build_equals_committed_files(self):
        copy = SiteCopy(self)
        result = copy.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        built = generated_files(copy.root / "website")
        committed = generated_files(SITE)
        self.assertEqual(sorted(built), sorted(committed))
        for name, content in built.items():
            self.assertTrue(content == committed[name], f"website/{name} is stale: run scripts/build-website.py")

    def assert_build_fails(self, copy, *expected):
        result = copy.build()
        self.assertNotEqual(result.returncode, 0)
        for text in expected:
            self.assertIn(text, result.stderr)
        self.assertEqual(generated_files(copy.root / "website"), {})

    def test_fails_when_a_language_lacks_a_key(self):
        copy = SiteCopy(self)
        copy.edit_texts("es", lambda texts: texts.pop("hero_download"))
        self.assert_build_fails(copy, "es: missing key 'hero_download'")

    def test_fails_when_a_placeholder_has_no_value(self):
        copy = SiteCopy(self)
        for language in ("en", *TRANSLATED):
            copy.edit_texts(language, lambda texts: texts.pop("hero_download"))
        self.assert_build_fails(copy, "de: home.html: no value for placeholder 'hero_download'")

    def test_fails_when_a_key_is_unused(self):
        copy = SiteCopy(self)
        for language in ("en", *TRANSLATED):
            copy.edit_texts(language, lambda texts: texts.update(orphan="x"))
        self.assert_build_fails(copy, "en: key 'orphan' is used by no template")


class PagesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pages = {url_of(path): PageParser(path) for path in sorted(SITE.rglob("*.html"))}

    def test_every_language_has_a_home_page(self):
        for url in ("/", "/es/", "/de/"):
            with self.subTest(url):
                self.assertEqual(set(self.pages[url].alternates), {"en", "es", "de", "x-default"})

    def test_lang_matches_the_url(self):
        for url, page in self.pages.items():
            with self.subTest(url):
                first = url.split("/")[1]
                self.assertEqual(page.lang, first if first in TRANSLATED else "en")

    def test_title_and_description_are_not_empty(self):
        for url, page in self.pages.items():
            with self.subTest(url):
                self.assertTrue(page.title.strip())
                self.assertTrue((page.description or "").strip())

    def test_canonical_is_the_page_itself(self):
        for url, page in self.pages.items():
            with self.subTest(url):
                self.assertEqual(page.canonicals, [BASE_URL + url])

    def test_hreflang_sets_are_reciprocal(self):
        for url, page in self.pages.items():
            with self.subTest(url):
                if not page.alternates:
                    self.assertEqual(page.lang, "en")
                    continue
                self.assertEqual(page.alternates[page.lang], BASE_URL + url)
                self.assertEqual(page.alternates["x-default"], page.alternates["en"])
                for target in page.alternates.values():
                    self.assertEqual(self.pages[target.removeprefix(BASE_URL)].alternates, page.alternates)

    def test_sitemap_lists_every_page_with_its_alternates(self):
        entries = ElementTree.parse(SITE / "sitemap.xml").getroot().findall(f"{SITEMAP}url")
        listed = {}
        for entry in entries:
            url = entry.findtext(f"{SITEMAP}loc")
            self.assertTrue(url.startswith(BASE_URL + "/"), url)
            listed[url.removeprefix(BASE_URL)] = {
                link.get("hreflang"): link.get("href")
                for link in entry.findall("{http://www.w3.org/1999/xhtml}link")}
        self.assertEqual(len(listed), len(entries))
        self.assertEqual(listed, {url: page.alternates for url, page in self.pages.items()})

    def test_internal_links_and_fragments_resolve(self):
        for url, page in self.pages.items():
            for link in page.links:
                target = urlsplit(link.removeprefix(BASE_URL))
                if target.scheme or target.netloc:
                    continue
                with self.subTest(page=url, link=link):
                    self.assertTrue(link.startswith((BASE_URL, "/", "#")), "not root-absolute")
                    path = target.path or url
                    self.assertTrue(file_of(path).is_file(), "no such file")
                    if target.fragment:
                        self.assertIn(target.fragment, self.pages[path].ids)

    def test_only_script_is_the_analytics_beacon_at_the_end_of_the_body(self):
        beacon = (ROOT / "website-src" / "partials" / "scripts.html").read_text(encoding="utf-8").strip()
        self.assertIn("static.cloudflareinsights.com/beacon.min.js", beacon)
        for url in self.pages:
            with self.subTest(url):
                text = file_of(url).read_text(encoding="utf-8")
                self.assertEqual(len(re.findall(r"<script[^>]*\ssrc=", text)), 1)
                self.assertTrue(text.rstrip().removesuffix("</html>").rstrip()
                                .removesuffix("</body>").rstrip().endswith(beacon))

    def test_no_page_references_client_side_translation(self):
        for url in self.pages:
            with self.subTest(url):
                text = file_of(url).read_text(encoding="utf-8")
                self.assertNotIn("i18n", text)

    def test_no_page_promises_any_display(self):
        for url in self.pages:
            with self.subTest(url):
                self.assertNotRegex(file_of(url).read_text(encoding="utf-8"), ANY_DISPLAY)

    def test_each_home_states_the_condition_and_macos_version(self):
        for language, sentence in STAYS_ON.items():
            with self.subTest(language):
                texts = json.loads((SITE / "l10n" / f"{language}.json").read_text(encoding="utf-8"))
                url = "/" if language == "en" else f"/{language}/"
                subtitle = texts["hero_subtitle"]
                self.assertIn(sentence, subtitle)
                self.assertIn("macOS 14", subtitle)
                self.assertIn(f"<p>{subtitle}</p>", file_of(url).read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
