# Builds a grounding test set: real public pages rendered headless in the system Chrome, each
# target's box measured in the page (0-1000 grid of the screenshot). No login, no personal data.
import json
import sys
from playwright.sync_api import sync_playwright

CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
PAGES = [
    (
        "wiki",
        "https://fr.wikipedia.org/wiki/2048_(jeu_vid%C3%A9o)",
        [
            ("Clique sur l'onglet Modifier", ("css", "#ca-edit a")),
            ("Clique sur l'onglet Discussion", ("css", "#ca-talk a")),
            ("Clique sur le lien Créer un compte", ("css", "#pt-createaccount-2 a, #pt-createaccount a")),
            ("Clique sur le bouton Rechercher", ("css", "#searchform button")),
            ("Dans le sommaire, clique sur Développement", ("css", "#toc-Développement a")),
            ("Clique sur Voir l'historique", ("css", "#ca-history a")),
            (
                "Clique sur le bouton des langues (34 langues)",
                ("css", "#p-lang-btn-checkbox, #p-lang-btn label, .mw-interlanguage-selector"),
            ),
            ("Dans Apparence, choisis le thème Sombre", ("text", "Sombre")),
            ("Clique sur Taille du texte Grande", ("text", "Grande")),
        ],
    ),
    (
        "github",
        "https://github.com/apple/swift-argument-parser",
        [
            ("Click the Issues tab", ("css", "a[href='/apple/swift-argument-parser/issues']")),
            ("Click the Pull requests tab", ("role", "link", "Pull requests")),
            ("Click the Actions tab", ("role", "link", "Actions")),
            (
                "Click the Star button",
                ("css", "a[aria-label*='Star' i], button[aria-label*='Star' i], form button:has-text('Star')"),
            ),
            ("Click the Fork button", ("css", "a[aria-label*='Fork' i], a:has-text('Fork')")),
            ("Click the README.md file in the file list", ("rowlink", "README.md")),
            ("Click the Package.swift file", ("rowlink", "Package.swift")),
            ("Click the Sources folder", ("rowlink", "Sources")),
            ("Click the green Code button", ("css", "button:has-text('Code')")),
            (
                "Click the Go to file search box",
                ("css", "input[placeholder*='Go to file' i], button:has-text('Go to file')"),
            ),
        ],
    ),
    (
        "lichess",
        "https://lichess.org/",
        [
            ("Clique sur Jouer contre l'ordinateur", ("text", "Jouer contre l'ordinateur")),
            ("Clique sur Défier un ami", ("text", "Défier un ami")),
            ("Clique sur Créer une partie dans le salon", ("text", "Créer une partie")),
            ("Clique sur le menu PROBLÈMES", ("css", "#topnav section:nth-of-type(2) > a")),
            ("Clique sur CONNEXION", ("css", "a.signin, a[href*='/login']")),
        ],
    ),
    (
        "2048",
        "https://play2048.co/",
        [
            ("Click the New Game button", ("css", "button:has-text('New Game'), a:has-text('New Game')")),
        ],
    ),
]
VIEWPORTS = [("dell", 1920, 1080), ("mac", 1440, 900)]

tasks = []
with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=CHROME, headless=True)
    for vname, w, h in VIEWPORTS:
        ctx = browser.new_context(viewport={"width": w, "height": h}, device_scale_factor=1, locale="fr-FR")
        page = ctx.new_page()
        for name, url, targets in PAGES:
            try:
                page.goto(url, wait_until="domcontentloaded", timeout=30000)
                page.wait_for_timeout(2500)
            except Exception as e:
                print("skip", name, e, file=sys.stderr)
                continue
            shot = f"{name}-{vname}.png"
            page.screenshot(path=shot)
            for instruction, spec in targets:
                kind = spec[0]
                if kind == "css":
                    loc = page.locator(spec[1]).first
                elif kind == "role":
                    loc = page.get_by_role(spec[1], name=spec[2], exact=True).first
                elif kind == "text":
                    loc = page.get_by_text(spec[1], exact=True).first
                else:
                    loc = page.locator("a[title='%s'], a:text-is('%s')" % (spec[1], spec[1])).first
                try:
                    box = loc.bounding_box(timeout=3000)
                except Exception:
                    box = None
                if not box or box["width"] < 2 or box["y"] + box["height"] > h or box["y"] < 0:
                    print("  no box:", name, vname, instruction, file=sys.stderr)
                    continue
                g = [
                    box["x"] / w * 1000,
                    box["y"] / h * 1000,
                    (box["x"] + box["width"]) / w * 1000,
                    (box["y"] + box["height"]) / h * 1000,
                ]
                tasks.append(
                    {
                        "image": shot,
                        "task": instruction,
                        "box": [round(v, 1) for v in g],
                        "size": [round(box["width"]), round(box["height"])],
                    }
                )
        ctx.close()
    browser.close()
json.dump(tasks, open("tasks.json", "w"), indent=1, ensure_ascii=False)
print(len(tasks), "tasks")
