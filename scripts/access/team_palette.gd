class_name TeamPalette
extends RefCounted
# The team colours on this player's screen: the colour preset the player picked (AccessSettings.colour_preset).
# It changes only what this screen draws (outlines, head markers, minimap, kill feed, flag badges); nothing in the
# match reads it. "default" is the game's own colours, unchanged.
# Each preset was picked so that, seen through a simulation of its colour vision (Machado et al. 2009, full
# severity), the two teams stand apart from each other and from every ground colour of the maps; high_contrast holds
# that for all three deficiencies and also differs in lightness, so it reads in greys. tests/suites/access.gd
# checks those numbers for every preset.

## preset -> [Bluejackets, Crimsons]
const PRESETS := {
	"default": [Color(0.16, 0.42, 0.95), Color(0.92, 0.2, 0.16)],
	"deuteranopia": [Color(0.55, 0.2, 1.0), Color(1.0, 0.95, 0.0)],
	"protanopia": [Color(0.65, 0.2, 1.0), Color(1.0, 1.0, 0.2)],
	"tritanopia": [Color(0.0, 1.0, 0.7), Color(1.0, 0.25, 0.2)],
	"high_contrast": [Color(0.2, 1.0, 1.0), Color(0.85, 0.0, 0.95)],
}
## What the panel calls each preset
const NAMES := {
	"default": "Default", "deuteranopia": "Deuteranopia (green-weak)", "protanopia": "Protanopia (red-weak)",
	"tritanopia": "Tritanopia (blue-weak)", "high_contrast": "High contrast",
}

## A unit team's colour on this screen (BaseCharacter.Team)
static func color(team: int) -> Color:
	if AccessSettings.colour_preset == "default" and CharacterVisual.TEAM_COLORS.has(team):
		return CharacterVisual.TEAM_COLORS[team]
	return (PRESETS[AccessSettings.colour_preset] as Array)[clampi(team, 0, 1)]

## A screen element's own team shade (a badge, a minimap dot): unchanged under "default", the preset's team colour
## under any other preset. `team` is BaseCharacter.Team.
static func shade(own: Color, team: int) -> Color:
	return own if AccessSettings.colour_preset == "default" else color(team)
