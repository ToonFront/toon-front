class_name CommanderWire
extends RefCounted
# A commander line on the wire (network block 70-79). The server picks the line from its facts and sends each
# listener, reliably, the bank id and the slot values; the client fills the line from its own bank and checks every
# value against the fact list again. No text travels but the bank id: a slot value is a count or its place in the
# fact's closed list (CommanderFacts.values_of), so a name cannot even be written into the packet. Packet 70:
#   [70][match u8][team u8][bits u8: 1 intercepted, 2 plain announcer][bank id: u8 length + ASCII]
#   [slot count u8] then each slot: [fact index u8, in CommanderFacts.FACTS order] and its value:
#   a count as u16, any other fact as u8, its index in the fact's list
# An older client ignores the type byte it does not know.

const LINE: int = 70
const INTERCEPTED: int = 1
const ANNOUNCER: int = 2
const MAX_ID: int = 32

## The packet; a slot whose value is not on its fact's list is left out (the client then does not say the line)
static func encode(match_id: int, team: int, intercepted: bool, announcer: bool, id: String, slots: Dictionary) -> PackedByteArray:
	var buf := NetProtocol.writer()
	buf.put_u8(LINE)
	buf.put_u8(match_id & 0xFF)
	buf.put_u8(clampi(team, 0, 255))
	buf.put_u8((INTERCEPTED if intercepted else 0) | (ANNOUNCER if announcer else 0))
	var raw := id.to_ascii_buffer()
	raw = raw.slice(0, MAX_ID)
	buf.put_u8(raw.size())
	buf.put_data(raw)
	var keys := CommanderFacts.keys()
	var out := {}
	for key: Variant in slots:
		if typeof(key) != TYPE_STRING or not keys.has(key):
			continue
		if CommanderFacts.kind_of(key) == CommanderFacts.COUNT:
			if CommanderFacts.valid(key, slots[key]):
				out[key] = int(slots[key])
		else:
			var at := CommanderFacts.values_of(key).find(slots[key])
			if at >= 0 and at < 255:
				out[key] = at
	buf.put_u8(out.size())
	for key: String in out:
		buf.put_u8(keys.find(key))
		if CommanderFacts.kind_of(key) == CommanderFacts.COUNT:
			buf.put_u16(out[key])
		else:
			buf.put_u8(out[key])
	return buf.data_array

## {match_id, team, intercepted, announcer, id, slots}; {} for anything that is not one whole packet 70
static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < 6 or bytes[0] != LINE:
		return {}
	var buf := NetProtocol.reader(bytes)
	buf.get_u8()
	var out := {"match_id": buf.get_u8(), "team": buf.get_u8()}
	var bits := buf.get_u8()
	out["intercepted"] = bits & INTERCEPTED != 0
	out["announcer"] = bits & ANNOUNCER != 0
	var n := buf.get_u8()
	if n > MAX_ID or buf.get_available_bytes() < n + 1:
		return {}
	var got: Array = buf.get_data(n)
	out["id"] = (got[1] as PackedByteArray).get_string_from_ascii() if n > 0 else ""
	var keys := CommanderFacts.keys()
	var slots := {}
	for i in buf.get_u8():
		if buf.get_available_bytes() < 2:
			return {}
		var at := buf.get_u8()
		if at >= keys.size():
			return {}
		var key: String = keys[at]
		if CommanderFacts.kind_of(key) == CommanderFacts.COUNT:
			if buf.get_available_bytes() < 2:
				return {}
			slots[key] = buf.get_u16()
		else:
			var values := CommanderFacts.values_of(key)
			var index := buf.get_u8()
			if index >= values.size():
				return {}
			slots[key] = values[index]
	if buf.get_available_bytes() != 0:
		return {}
	out["slots"] = slots
	return out

## A packet 70 reached the client (NetClient): the match's voice hears it
static func receive(main: Node, bytes: PackedByteArray) -> void:
	var voice := main.get_node_or_null("CommanderVoice") if main and is_instance_valid(main) else null
	if voice:
		voice.call("hear_packet", bytes)
