class_name VoteQuestion
extends Resource
# One question of the end-of-match vote (EndVote), as data. Its options are three lists of the same length: the id
# each sends, the label on its button, and what the match must have had for it to show ("" = always).

## What results_choice and the schema call it
@export var id: String = ""
## The event a tap sends (StatSchema.EVENTS names it)
@export var event: String = ""
## The property the answer goes in, and whether it goes as a number (the option id "4" sends 4)
@export var property: String = "choice"
@export var numeric: bool = false
@export var prompt: String = ""
## Asked on the device's matches whose number divides by this (1 = every match, 3 = one match in three)
@export var every_nth: int = 1
@export var option_ids: PackedStringArray = []
@export var option_labels: PackedStringArray = []
## A condition of the match an option needs ("" = none). "commander_speaks": a commander line was on screen.
@export var option_needs: PackedStringArray = []
