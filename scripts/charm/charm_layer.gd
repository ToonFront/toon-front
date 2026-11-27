class_name CharmLayer
extends Node
# The Saltwhistle running jokes (GAME_DESIGN 4.1): the small things that make the game remembered. Each one is a
# child of this node. None changes the match: they read its signals and draw from their own seeded generators (never
# the global one), so a seeded match plays the same with or without them. Installed per match scene by Main.
#   SentPacking   a beaten toon goes in a puff and leaves its hat on the ground (scripts/charm/sent_packing.gd)
#   HatGull       now and then a gull swoops down and flies off the map with a resting hat (scripts/charm/hat_gull.gd)
#   TaxNotices    the Governor's Tax Notice board at each camp, one absurd tea tax a match (scripts/charm/tax_notices.gd)
#   Shouts        "Hip, hip!" - "Huzzah!": a mate near answers a shout, three make a chant (scripts/charm/shouts.gd)
#   Parrot        the lighthouse parrot repeats the last radio line, badly, to a player near it (scripts/charm/parrot.gd)

## Off: nothing is made (the checks compare a match with and without the jokes)
static var enabled: bool = true

static func attach(main: Node) -> CharmLayer:
	var gm := main.get_node_or_null("GameManager") as GameManager
	if not enabled or gm == null:
		return null
	var layer := CharmLayer.new()
	layer.name = "CharmLayer"
	main.add_child(layer)
	if gm.net_role != GameManager.NetRole.SERVER: # a match server draws nothing
		var packing := SentPacking.make(gm)
		layer.add_child(packing)
		layer.add_child(HatGull.make(packing))
		layer.add_child(TaxNotices.make(gm))
		layer.add_child(Shouts.make(gm))
		var parrot := Parrot.make(main, gm)
		if parrot:
			layer.add_child(parrot)
	return layer
