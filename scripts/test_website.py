#!/usr/bin/env python3
"""Checks the generated website. Usage: python3 scripts/test_website.py"""
import html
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
from urllib.robotparser import RobotFileParser

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / "website"
BASE_URL = "https://simpledisplay.app"
TRANSLATED = ("es", "de")
HOMES = ("/", "/es/", "/de/")
COMPARISON = "/free-betterdisplay-alternative"
PRIVACY = {"en": "/privacy", "es": "/es/privacy", "de": "/de/privacy"}
NOT_FOUND = "/404"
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
        self.robots = None
        self.alternates = {}
        self.links = []
        self.ids = set()
        self.structured_data = []
        self._in_title = False
        self._in_structured_data = False
        self.feed(path.read_text(encoding="utf-8"))

    def handle_starttag(self, tag, attributes):
        attributes = dict(attributes)
        if "id" in attributes:
            self.ids.add(attributes["id"])
        if tag == "html":
            self.lang = attributes.get("lang")
        elif tag == "title":
            self._in_title = True
        elif tag == "script" and attributes.get("type") == "application/ld+json":
            self._in_structured_data = True
            self.structured_data.append("")
        elif tag == "meta" and attributes.get("name") == "description":
            self.description = attributes.get("content")
        elif tag == "meta" and attributes.get("name") == "robots":
            self.robots = attributes.get("content")
        if tag == "link" and attributes.get("rel") == "canonical":
            self.canonicals.append(attributes["href"])
        elif tag == "link" and attributes.get("rel") == "alternate":
            self.alternates[attributes["hreflang"]] = attributes["href"]
        else:
            self.links += [attributes[name] for name in ("href", "src") if name in attributes]

    def handle_endtag(self, tag):
        if tag == "title":
            self._in_title = False
        elif tag == "script":
            self._in_structured_data = False

    def handle_data(self, data):
        if self._in_title:
            self.title += data
        if self._in_structured_data:
            self.structured_data[-1] += data


def url_of(path):
    return "/" + path.relative_to(SITE).as_posix().removesuffix("index.html").removesuffix(".html")


def file_of(url_path):
    target = SITE / unquote(url_path).lstrip("/")
    if url_path.endswith("/"):
        return target / "index.html"
    return target if target.suffix else target.with_suffix(".html")


def generated_files(site):
    return {path.relative_to(site).as_posix(): path.read_bytes()
            for path in [*site.rglob("*.html"), *site.glob("sitemap.xml")]}


class InstallTest(unittest.TestCase):
    def test_every_language_offers_homebrew_after_the_dmg(self):
        command = "brew install --cask SamuelRioTz/tap/simpledisplay"
        for url in ("/", "/es/", "/de/"):
            with self.subTest(url):
                card = file_of(url).read_text(encoding="utf-8").split('id="get-started"')[1]
                self.assertLess(card.index("SimpleDisplay.dmg"), card.index(command))
        self.assertIn(command, (ROOT / "README.md").read_text(encoding="utf-8"))


class CrawlerFilesTest(unittest.TestCase):
    CRAWLERS = ("Googlebot", "Google-Extended", "bingbot", "OAI-SearchBot", "GPTBot", "PerplexityBot",
                "Applebot", "Applebot-Extended", "DuckAssistBot", "CCBot", "*")

    def test_robots_lets_every_listed_crawler_in_and_names_the_sitemap(self):
        lines = (SITE / "robots.txt").read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[:len(self.CRAWLERS)], [f"User-agent: {name}" for name in self.CRAWLERS])
        robots = RobotFileParser()
        robots.parse(lines)
        for name in self.CRAWLERS:
            with self.subTest(name):
                self.assertTrue(robots.can_fetch(name, BASE_URL + "/"))
        self.assertEqual(robots.site_maps(), [BASE_URL + "/sitemap.xml"])

    def test_llms_links_to_this_site_resolve_to_files(self):
        text = (SITE / "llms.txt").read_text(encoding="utf-8")
        links = re.findall(re.escape(BASE_URL) + r"[^)\s]*", text)
        self.assertTrue(links)
        for link in links:
            with self.subTest(link):
                self.assertTrue(file_of(urlsplit(link).path).is_file(), "no such file")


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

    def test_structured_data_cannot_close_its_script_element(self):
        copy = SiteCopy(self)
        description = "a </script><b> description"
        copy.edit_texts("en", lambda texts: texts.update(meta_description=description))
        result = copy.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        page = PageParser(copy.root / "website" / "index.html")
        self.assertEqual([json.loads(block)["description"] for block in page.structured_data], [description])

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

    def indexed_pages(self):
        return {url: page for url, page in self.pages.items() if url != NOT_FOUND}

    def test_canonical_is_the_page_itself(self):
        for url, page in self.indexed_pages().items():
            with self.subTest(url):
                self.assertEqual(page.canonicals, [BASE_URL + url])

    def test_not_found_page_is_not_indexed_and_links_home(self):
        page = self.pages[NOT_FOUND]
        self.assertEqual(page.robots, "noindex")
        self.assertEqual(page.canonicals, [])
        self.assertEqual(page.alternates, {})
        self.assertIn("/", page.links)
        self.assertEqual([url for url, other in self.pages.items() if other.robots], [NOT_FOUND])

    def test_wrangler_publishes_the_site_on_its_domain_without_the_source_texts(self):
        # Kept free of comments so that the json module can read it.
        config = json.loads((ROOT / "wrangler.jsonc").read_text(encoding="utf-8"))
        self.assertEqual(config["assets"], {"directory": "./website", "html_handling": "auto-trailing-slash",
                                            "not_found_handling": "404-page"})
        self.assertEqual(config["routes"], [{"pattern": urlsplit(BASE_URL).netloc, "custom_domain": True}])
        self.assertIn("l10n/", (SITE / ".assetsignore").read_text(encoding="utf-8").splitlines())

    def test_no_internal_link_ends_in_html(self):
        for url, page in self.pages.items():
            for link in page.links:
                if link.startswith(("/", BASE_URL)):
                    with self.subTest(page=url, link=link):
                        self.assertFalse(urlsplit(link).path.endswith(".html"))

    def test_every_page_links_to_the_comparison_as_english(self):
        for url in self.pages:
            with self.subTest(url):
                text = file_of(url).read_text(encoding="utf-8")
                self.assertIn(f'<a href="{COMPARISON}" hreflang="en">', text.split("<footer>")[1])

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
        self.assertEqual(listed, {url: page.alternates for url, page in self.indexed_pages().items()})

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

    def test_nothing_links_to_an_unpublished_page(self):
        sitemap = ElementTree.parse(SITE / "sitemap.xml").getroot()
        links = {"sitemap.xml": [loc.text for loc in sitemap.iter(f"{SITEMAP}loc")],
                 "llms.txt": re.findall(re.escape(BASE_URL) + r"[^)\s]*",
                                        (SITE / "llms.txt").read_text(encoding="utf-8"))}
        links.update({url: page.links + list(page.alternates.values()) for url, page in self.pages.items()})
        for source, targets in links.items():
            for link in targets:
                target = urlsplit(link.removeprefix(BASE_URL))
                if target.scheme or target.netloc or Path(target.path).suffix not in ("", ".html"):
                    continue
                with self.subTest(source=source, link=link):
                    self.assertIn(target.path or source, self.pages)

    def test_only_script_is_the_analytics_beacon_at_the_end_of_the_body(self):
        beacon = (ROOT / "website-src" / "partials" / "scripts.html").read_text(encoding="utf-8").strip()
        self.assertIn("static.cloudflareinsights.com/beacon.min.js", beacon)
        self.assertLessEqual({*HOMES, COMPARISON, NOT_FOUND}, set(self.pages))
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
                self.assertIn(f"<p>{html.escape(subtitle)}</p>", file_of(url).read_text(encoding="utf-8"))

    def test_each_home_describes_the_app_as_structured_data(self):
        self.assertEqual({url for url, page in self.pages.items() if page.structured_data}, set(HOMES))
        for url in HOMES:
            page = self.pages[url]
            with self.subTest(url):
                self.assertEqual(len(page.structured_data), 1)
                data = json.loads(page.structured_data[0])
                self.assertEqual(data["@type"], "SoftwareApplication")
                self.assertEqual(data["description"], page.description)
                self.assertEqual([data["url"]], page.canonicals)
                self.assertEqual(data["inLanguage"], page.lang)
                self.assertIn(data["downloadUrl"], page.links)
                self.assertEqual(data["offers"]["price"], 0)

    def test_no_page_claims_ratings_reviews_or_faq_markup(self):
        for url in self.pages:
            with self.subTest(url):
                text = file_of(url).read_text(encoding="utf-8")
                self.assertNotRegex(text, r'aggregateRating|"review|itemprop="review|FAQPage')

    def test_each_home_shows_the_faq_in_its_html(self):
        for url in HOMES:
            page = self.pages[url]
            with self.subTest(url):
                self.assertIn("faq", page.ids)
                path = SITE / "l10n" / f"{page.lang}.json"
                texts = json.loads(path.read_text(encoding="utf-8"))
                text = file_of(url).read_text(encoding="utf-8")
                for number in range(1, 8):
                    self.assertIn(f"<h3>{html.escape(texts[f'faq_q{number}'])}</h3>", text)
                    self.assertIn(f"<p>{html.escape(texts[f'faq_a{number}'])}</p>", text)


class ComparisonTest(unittest.TestCase):
    SOURCES = (
        "https://betterdisplay.pro/guide/licensing/free-and-pro-features/",
        "https://github.com/SamuelRioTz/SimpleDisplay/tree/v1.7.0",
    )

    def setUp(self):
        self.text = file_of(COMPARISON).read_text(encoding="utf-8")

    def test_every_table_row_has_both_sources_and_the_date(self):
        body = self.text.split("<tbody>")[1].split("</tbody>")[0]
        rows = re.findall(r"<tr>.*?</tr>", body, re.DOTALL)
        self.assertTrue(rows)
        for row in rows:
            with self.subTest(row):
                for source in self.SOURCES:
                    self.assertIn(f'href="{source}"', row)
                self.assertIn("checked&nbsp;2026-12-31", row)

    def test_says_betterdisplay_covers_more_and_when_to_choose_it(self):
        self.assertIn("the free part of BetterDisplay covers much more than SimpleDisplay does", self.text)
        self.assertIn("<h2>When BetterDisplay is the better choice</h2>", self.text)

class LegalTest(unittest.TestCase):
    APPLE_ENDORSEMENT = re.compile(
        r"(notari[sz]\w*|signed|firmad\w+|signiert)[^.<]{0,40}?\b(by|por|von) Apple"
        r"|\b(by|por|von) Apple (notari|signiert)|malware",
        re.IGNORECASE)
    TRADEMARK = {
        "en": "Mac, MacBook, Mac mini and macOS are trademarks of Apple Inc.",
        "es": "Mac, MacBook, Mac mini y macOS son marcas comerciales de Apple Inc.",
        "de": "Mac, MacBook, Mac mini und macOS sind Marken der Apple Inc.",
    }
    COUNTDOWN = {"en": "unless you click Keep off", "es": "salvo que pulses Mantener apagado",
                 "de": "auf „Ausgeschaltet lassen“ klickst"}

    def setUp(self):
        self.pages = {url_of(path): PageParser(path) for path in sorted(SITE.rglob("*.html"))}

    def test_nothing_says_apple_checked_the_app(self):
        files = [*SITE.rglob("*.html"), SITE / "llms.txt", ROOT / "README.md"]
        for path in files:
            with self.subTest(path.relative_to(ROOT).as_posix()):
                self.assertNotRegex(path.read_text(encoding="utf-8"), self.APPLE_ENDORSEMENT)

    def test_every_page_has_the_trademark_line_and_its_privacy_link(self):
        for url, page in self.pages.items():
            with self.subTest(url):
                footer = file_of(url).read_text(encoding="utf-8").split("<footer>")[1]
                self.assertIn(self.TRADEMARK[page.lang], footer)
                self.assertIn(f'href="{PRIVACY[page.lang]}"', footer)
        self.assertIn(self.TRADEMARK["en"], (ROOT / "README.md").read_text(encoding="utf-8"))

    def test_privacy_exists_in_every_language(self):
        for language, url in PRIVACY.items():
            with self.subTest(url):
                self.assertEqual(self.pages[url].lang, language)
                self.assertEqual(set(self.pages[url].alternates), {"en", "es", "de", "x-default"})

    def test_recovery_text_is_next_to_the_main_download(self):
        downloads = {COMPARISON: ("en", "<h2>Download</h2>")}
        downloads.update({url: (language, 'id="get-started"') for language, url in zip(("en", "es", "de"), HOMES)})
        for url, (language, start) in downloads.items():
            with self.subTest(url):
                section = file_of(url).read_text(encoding="utf-8").split(start)[1].split("</section>")[0]
                section = section.split("</main>")[0]
                self.assertIn(self.COUNTDOWN[language], section)
                self.assertIn("GPL-3.0", section)
        top = (ROOT / "README.md").read_text(encoding="utf-8").split("\n---\n")[0]
        self.assertIn("unless you click **Keep off**", top)


if __name__ == "__main__":
    unittest.main()
