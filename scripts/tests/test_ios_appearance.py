"""Offline checks of the SwiftUI colors used by the timetable and enabled controls."""
from pathlib import Path
import re
import unittest


PACKAGES = Path(__file__).resolve().parents[2] / "ios" / "Packages"
WHITE = "FFFFFF"
HEX = r"0x([\dA-Fa-f]{6})"


def source(file, module="UniPOFeatures"):
    path = PACKAGES / module / "Sources" / module / (file + ".swift")
    return re.sub(r"(?m)^\s*//.*$", "", path.read_text(encoding="utf-8"))


def compact(code):
    return re.sub(r"\s+", "", code)


def luminance(rgb):
    def linear(channel):
        value = channel / 255
        return value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4

    return sum(factor * linear(channel) for factor, channel in
               zip((0.2126, 0.7152, 0.0722), bytes.fromhex(rgb)))


def composite(ink, base, opacity):
    return bytes(round(a * opacity + b * (1 - opacity))
                 for a, b in zip(bytes.fromhex(ink), bytes.fromhex(base))).hex()


class IOSAppearanceTests(unittest.TestCase):
    def setUp(self):
        self.theme = source("Theme", "UniPOUI").split("public enum UniColor {", 1)[1].split("\n}", 1)[0]
        self.colors = {name: (day, night) for name, day, night in re.findall(
            rf"let\s+(\w+)\s*=\s*semantic\(\s*{HEX}\s*,\s*{HEX}\s*\)", self.theme)}
        for name, target in re.findall(r"(?m)^\s*public static let (\w+) = (\w+)[ \t]*$", self.theme):
            self.assertIn(target, self.colors, name)
            self.colors[name] = self.colors[target]

    def assertContrast(self, foreground, background, minimum=4.5):
        low, high = sorted((luminance(foreground), luminance(background)))
        self.assertGreaterEqual((high + 0.05) / (low + 0.05), minimum,
                                f"#{foreground} on #{background}")

    def assertUses(self, code, *fragments):
        """Ignore Swift formatting and show just the missing expression on failure."""
        code = compact(code)
        for fragment in fragments:
            self.assertTrue(compact(fragment) in code, f"Missing Swift expression: {fragment}")

    def test_system_preference_and_both_explicit_appearances(self):
        root, settings = source("RootView"), source("SettingsViews")
        self.assertUses(self.theme, "trait.userInterfaceStyle == .dark ? dark : light")
        for mode, style in (("system", "nil"), ("light", ".light"), ("dark", ".dark")):
            self.assertUses(root, f"case .{mode}: return {style}")
        for page in (root, settings):
            self.assertUses(page, "@AppStorage(CampusAppearance.key) private var appearance: CampusAppearance = .system",
                            ".preferredColorScheme(appearance.preferredScheme)")
        self.assertUses(settings, "AppearanceSamples(current: $appearance)", "ForEach(CampusAppearance.allCases)",
                        "current = mode", r".environment(\.colorScheme, dark ? .dark : .light)")
        for mode in (0, 1):
            for role in ("ink", "inkSoft", "secondary", "tertiary", "link", "danger"):
                for base in ("surface", "paper"):
                    with self.subTest(mode=mode, role=role, base=base):
                        self.assertContrast(self.colors[role][mode], self.colors[base][mode])

    def test_chat_ink_and_retired_interface_swatches(self):
        for mode in (0, 1):
            self.assertContrast(self.colors["sentInk"][mode], self.colors["sentBubble"][mode], 7.0)
        for name in ("MessagesView", "RoomTranscript"):
            self.assertUses(source(name), "UniColor.sentInk", "UniColor.sentBubble")
        forbidden = {"305FA2", "365F9E", "315F9F", "5786C5", "5E7848",
                     "6040D2", "6C4AE4", "6E4BE5", "C3B3FF", "EBE6FF", "48396D"}
        for role in ("actionFill", "actionInk", "sentBubble", "sentInk", "ink", "link",
                     "paper", "surface", "secondary", "tertiary", "mist"):
            for color in self.colors[role]:
                rgb = bytes.fromhex(color)
                self.assertLessEqual(max(rgb) - min(rgb), 6, (role, color))
        self.assertEqual(self.colors["actionFill"], ("242426", "F4F4F5"))
        self.assertEqual(self.colors["sentBubble"], ("F0F0F2", "333338"))
        self.assertUses(source("ChatReply"),
                        "armed ? UniColor.actionInk : UniColor.secondary",
                        "armed ? UniColor.actionFill : UniColor.paper")
        for path in PACKAGES.glob("UniPO*/Sources/*/*.swift"):
            contents = path.read_text(encoding="utf-8")
            values = {v.upper() for v in re.findall(r"(?:0x|#)([a-fA-F0-9]{6})(?![a-fA-F0-9])", contents)}
            for rgb in re.findall(r"\b(?:UI)?Color\(\s*red:\s*([0-9.]+),\s*green:\s*([0-9.]+),\s*blue:\s*([0-9.]+)", contents):
                values.add("".join(f"{round(float(v) * 255):02X}" for v in rgb))
            self.assertFalse(forbidden & values, path.name)

    def test_passport_backdrop_is_neutral_even_when_wearing_a_coloured_pin(self):
        backdrop = source("PassportArtwork").split("struct PassportHeader:", 1)[0]
        self.assertNotIn("passport_", backdrop)
        self.assertNotIn("Image(", backdrop)
        pigments = re.findall(HEX, backdrop)
        self.assertTrue(pigments)
        for value in pigments:
            rgb = bytes.fromhex(value)
            self.assertLessEqual(max(rgb) - min(rgb), 8, value)
            self.assertContrast(WHITE, value, 7)
            self.assertContrast(WHITE, composite(WHITE, value, 0.11), 4.5)

    def test_enabled_buttons_include_tint_over_both_actual_surfaces(self):
        interaction = source("Interaction", "UniPOUI")
        self.assertUses(interaction,
                        "configuration.role == .destructive ? UniColor.danger : UniColor.inkSoft",
                        "let destructive = configuration.role == .destructive",
                        "let ink = destructive ? UniColor.danger : UniColor.link",
                        "let fill = destructive ? UniColor.dangerFill : UniColor.actionFill",
                        ".foregroundStyle(primary ? (destructive ? Color.white : UniColor.actionInk) : ink)",
                        ".foregroundStyle(active ? UniColor.ink : UniColor.secondary)")
        match = re.search(r"\.background\(primary\?fill:ink\.opacity\(([\d.]+)\),", compact(interaction))
        self.assertIsNotNone(match, "Update the compositing test if the secondary button background changes")
        opacity = float(match[1])
        self.assertTrue(0 < opacity < 1)
        for mode in (0, 1):
            for ink, fill in (("link", "actionFill"), ("danger", "dangerFill")):
                with self.subTest(mode=mode, ink=ink):
                    text_on_fill = WHITE if fill == "dangerFill" else self.colors["actionInk"][mode]
                    self.assertContrast(text_on_fill, self.colors[fill][mode], 4.5 if fill == "dangerFill" else 7)
                    text = self.colors[ink][mode]
                    for base in ("surface", "paper"):
                        self.assertContrast(text, composite(text, self.colors[base][mode], opacity))
        # The photo viewer is black even in light mode. Its retry button needs
        # a contrasting opaque treatment, independent of inherited tint.
        self.assertUses(source("PostMedia"), 'Button("重新加载") { reload += 1 }.buttonStyle(UniAction(primary: true))')

    def test_primary_button_spinners_keep_contrast_in_both_appearances(self):
        folder = PACKAGES / "UniPOFeatures/Sources/UniPOFeatures"
        for name in ("BadgeViews", "RoomPollReader", "MarketWatchEditor", "OnboardingView"):
            with self.subTest(screen=name):
                source = (folder / (name + ".swift")).read_text(encoding="utf-8-sig")
                self.assertRegex(source, r"UniBusy\(\)(?:\.controlSize\([^)]*\))?\.tint\(UniColor\.actionInk\)")
        task = (folder / "TaskDetailView.swift").read_text(encoding="utf-8-sig")
        self.assertIn("UniBusy().tint(detail.completed ? UniColor.ink : UniColor.actionInk)", task)

    def test_each_course_look_has_eight_readable_named_colors(self):
        swift = source("QuickCourseSheet")
        groups = re.findall(r"static let (\w+)Palette:\s*\[CourseTone\]\s*=\s*\{(.*?)\}\(\)", swift, re.S)
        self.assertCountEqual(["sky", "lake", "ink"], [name for name, _ in groups])
        pattern = rf'CourseTone\("([^"]+)",values\[(\d+)\],{HEX},{HEX},{HEX}\)'
        for look, body in groups:
            self.assertUses(swift, f"case .{look}: return CourseTone.{look}Palette")
            values = re.search(r"let\s+values\s*=\s*\[([^\]]+)\]", body)
            self.assertIsNotNone(values, look)
            inks = re.findall(HEX, values[1])
            tones = re.findall(pattern, compact(body))
            self.assertEqual(8, len(inks), look)
            self.assertEqual(8, len(set(inks)), look)
            self.assertEqual(8, compact(body).count("CourseTone("), look)
            self.assertEqual([str(n) for n in range(8)], [row[1] for row in tones], look)
            for column in (0, 2, 3, 4):  # accessible name, light fill, dark fill, dark edge
                self.assertEqual(8, len({row[column] for row in tones}), (look, column))
            for name, slot, day, night, night_edge in tones:
                ink = inks[int(slot)]
                for mode, tile, edge in ((0, day, ink), (1, night, night_edge)):
                    with self.subTest(look=look, slot=slot, name=name, mode=mode):
                        self.assertContrast(WHITE, ink)  # live courses, detail title and checkmark
                        self.assertContrast(self.colors["inkSoft"][mode], tile)  # course name
                        self.assertContrast(self.colors["secondary"][mode], tile)  # room number
                        self.assertContrast(edge, tile, 3.0)
                        for base in ("surface", "paper"):
                            self.assertContrast(edge, self.colors[base][mode], 3.0)
                        if mode:
                            self.assertContrast(edge, ink, 3.0)  # night border around the swatch

    def test_timetable_uses_the_tested_foregrounds_edges_and_fills(self):
        theme, grid = source("QuickCourseSheet"), source("CourseWeekGrid")
        self.assertUses(theme, "appearance == .dark ? dark : light", "appearance == .dark ? lightEdge : ink",
                        "let tone = skin.tones[row * 3 + column]", ".fill(tone.background(scheme))")
        for field in ("light", "dark", "ink", "lightEdge"):
            self.assertUses(theme, f"self.{field} = Color(hex: {field})")
        self.assertUses(grid, r"@Environment(\.colorScheme) private var scheme",
                        "let tone = look.tones[course.color]",
                        ".background(live ? tone.ink : tone.background(scheme), in: shape)",
                        ".foregroundStyle(live ? Color.white : UniColor.inkSoft)",
                        ".foregroundStyle(live ? Color.white : UniColor.secondary)",
                        ".overlay(alignment: roomy ? .leading : .top)",
                        ".strokeBorder(chosen && !live ? tone.edge(scheme) : .clear,")
        self.assertEqual(2, compact(grid).count(".fill(tone.edge(scheme))"))
        self.assertUses(source("CourseArtworkSheet"), r".environment(\.colorScheme, .light)")

    def test_course_preferences_keep_existing_indices_and_identity_bound_look(self):
        self.assertUses(source("CourseFocus", "UniPOCore"),
                        'case sky = "晴空", lake = "青岚", ink = "水墨"',
                        'key = "course.ui." + Data(base.absoluteString.utf8).base64EncodedString() +'
                        ' "." + (owner.map(String.init) ?? "guest")',
                        'CourseLook(rawValue: defaults.string(forKey: key + ".look") ?? "") ?? .sky',
                        'defaults.set(newValue.rawValue, forKey: key + ".look")')
        self.assertUses(source("SchoolSchedule", "UniPOCore"), "(0...7).contains(color)")
        board = source("CourseBoard")
        self.assertUses(board, "CoursePreferences(base: AppConfig.apiBaseURL, owner: library.ownerID)",
                        "look = preferences.look", "settings.look = value")
        for view in ("CourseList", "CourseEditor", "CourseInfo", "CourseArtworkSheet", "CourseRow"):
            self.assertIsNotNone(re.search(rf"\b{view}\([^)]*look:\s*look", board), view)
        self.assertUses(source("CourseEditors"),
                        "let tones = look.tones", "let tone = tones[index]", "Button { value.color = index }",
                        ".accessibilityLabel(tone.name)", ".accessibilityAddTraits(selected ? .isSelected : [])",
                        "CourseEditor(term: current, request: request, look: look)")


if __name__ == "__main__":
    unittest.main()
