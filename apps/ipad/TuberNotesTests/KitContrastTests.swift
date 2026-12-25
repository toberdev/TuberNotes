import Testing
import TNModel
@testable import TuberNotes

/// Words reach 4.5:1 on what they sit on, and every gray keeps the ground's
/// temperature (`Docs/Design/Feel.md`, *Color and depth*), in every theme
/// this build ships.
@Suite("The kit's words read and its grays keep the ground's temperature")
struct KitContrastTests {
    @Test("Words and muted words reach 4.5:1 on every surface words sit on, in every theme", arguments: Theme.presets)
    func wordsRead(preset: ThemePreset) {
        let theme = preset.theme
        for surface in theme.wordSurfaces {
            #expect(Theme.contrast(theme.text, surface) >= Theme.wordContrast, "\(preset.name): the ink on \(surface)")
            #expect(Theme.contrast(theme.muted, surface) >= Theme.wordContrast, "\(preset.name): muted on \(surface)")
        }
    }

    /// The floor takes muted no nearer the ink than it must: where 30% reads,
    /// muted is 30%, so Slate's hierarchy of ink over muted is what it was.
    @Test("Muted is the ink 30% toward the chrome wherever that reads")
    func mutedKeepsItsStepWhereItCan() {
        for theme in [Theme.slate, .slateDark, .macaron] {
            #expect(theme.muted == Theme.mix(theme.ink, toward: theme.chrome, 0.30))
        }
    }

    /// Slate's chrome is white, so its grays used to be the ink's neutral:
    /// a segment of #EBEBEB on a ground of #F3F4F6. Now they carry the
    /// ground's cool cast.
    @Test("Slate's grays are as cool as its ground")
    func slatesGraysAreCool() {
        let slate = Theme.slate
        #expect(slate.segment == RGBA8(rgba: 0xEAEB_EDFF))
        #expect(slate.hover == RGBA8(rgba: 0xEFF1_F3FF))
        #expect(slate.panel == RGBA8(rgba: 0xF9FB_FDFF))
        let ground = Int(slate.ground.blue) - Int(slate.ground.red)
        for gray in [slate.segment, slate.hover, slate.panel] {
            #expect(Int(gray.blue) - Int(gray.red) >= ground)
        }
    }

    /// A chrome that already carries the ground's tint, as every dark
    /// theme's does, keeps the grays it mixed.
    @Test("A chrome tinted as its ground is keeps the grays it mixes", arguments: [Theme.slateDark, Theme.macaronDark])
    func tintedChromeKeepsItsGrays(theme: Theme) {
        #expect(theme.segment == Theme.mix(theme.chrome, toward: theme.ink, 0.12))
        #expect(theme.hover == Theme.mix(theme.chrome, toward: theme.ink, 0.065))
    }
}
