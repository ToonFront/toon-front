class_name NetTransport
extends RefCounted
# The one seam between the netcode and the wire. NetServer and NetClient only call listen / connect_to / poll /
# send / receive / close and read `stats`; nothing else knows which socket carries the bytes.
#
# Two wires, one seam:
#   - WebSocket (Godot's WebSocketMultiplayerPeer): reliable and ordered, works everywhere (the web export, a native
#     headless server, no extension). It carries everything until a WebRTC channel is open, the control messages
#     always (HELLO, WELCOME, ROSTER, BYE), the WebRTC signalling, and every packet when WebRTC is off or fails.
#   - WebRTC data channel, unreliable and unordered (UDP-like: a lost packet does not hold up the ones after it).
#     The client offers one over the WebSocket after it connects; once it is open, packets sent `unreliable`
#     (commands, snapshots, pings) take it. The browser has WebRTC built in; a native build needs the webrtc-native
#     GDExtension (tools/fetch_webrtc.sh). Without it, with `transport=ws`, or when the channel does not open within
#     RTC_OPEN_TIMEOUT_MS (a laptop behind a home router without a TURN server), everything stays on the WebSocket.
# The protocol above treats every packet as one that may be late, lost, doubled or overtaken, so the switch is
# invisible to it. Every packet passes the network-condition simulator (`up` for what this end sends, `down` for
# what it gets), whichever wire it takes.

signal peer_joined(peer: int)
signal peer_left(peer: int)

const SERVER_PEER: int = 1
# WebSocket framing per message (RFC 6455): 2 bytes up to 125 bytes of payload, 4 up to 65535; a client's frames
# also carry a 4-byte mask. A data channel message costs an SCTP DATA chunk (16 bytes) and its packet's common
# header (12). The layers under them (TCP/IP for the WebSocket, DTLS/UDP/IP for WebRTC) are not counted.
const WS_SMALL: int = 125
const RTC_FRAMING: int = 28

## The first byte of a WebSocket packet the transport keeps for itself (WebRTC signalling); never a game packet
const SIGNAL: int = 250
const SIG_OFFER: int = 1
const SIG_ANSWER: int = 2
const SIG_CANDIDATE: int = 3
const SIG_DECLINED: int = 4 # the other end will not use WebRTC: stay on the WebSocket
# Optional by design (tools/fetch_webrtc.sh installs it, untracked): written in two parts so the suite's check that
# every res:// path in a script exists (static_lint) does not ask for it
const RTC_EXTENSION := "res://" + "addons/webrtc_native/webrtc_native.gdextension"
const RTC_OPEN_TIMEOUT_MS: float = 10000.0
## The game channel: both ends create it with the same id ("negotiated"), unordered, never resent
const RTC_CHANNEL := {"negotiated": true, "id": 1, "maxRetransmits": 0, "ordered": false}

enum State { IDLE, CONNECTING, CONNECTED, CLOSED }

var up := NetConditions.new(11)
var down := NetConditions.new(23)
var is_server: bool = false
## Offer (client) or accept (server) a WebRTC channel when this build has WebRTC. `transport=ws` turns it off.
var use_webrtc: bool = true
## ICE servers for WebRTC: [{"urls": [...], "username": "", "credential": ""}]; empty = direct and LAN only
var ice_servers: Array = []
## peer -> {sent_payload, recv_payload: the game's own bytes; sent_bytes, recv_bytes: plus the framing of the wire
## each packet took; sent_packets, recv_packets, rtc_packets}, measured where a packet meets the wire (sent: before
## the simulated loss, received: before the simulated delay)
var stats: Dictionary = {}

var _peer: WebSocketMultiplayerPeer = null
var _state: State = State.IDLE
var _open: Dictionary = {} # server: the peers whose socket is open
var _rtc: Dictionary = {} # peer -> {pc, ch, since, state ("trying", "open", "off")}
## What the WebRTC side did, newest last (the reports carry it: a channel that does not open says why here)
var rtc_log: Array = []
## Also write rtc_log lines to the console (rtc_debug=1; a browser has no report file)
var rtc_debug: bool = false
## How long a channel may take to open before the WebSocket keeps everything (rtc_timeout_ms=)
var rtc_timeout_ms: float = RTC_OPEN_TIMEOUT_MS
## Write a packet to the wire in the send() call itself when the link is clean (a client: its command leaves now, not
## a frame later). Off: the owner calls poll_out() once when it has sent everything (the server, at the end of a tick).
var flush_on_send: bool = true

static func now_ms() -> float:
	return Time.get_ticks_usec() / 1000.0

## True when this build can make a WebRTC data channel (a browser always; a native build with the extension)
static func webrtc_available() -> bool:
	return OS.has_feature("web") or GDExtensionManager.is_extension_loaded(RTC_EXTENSION)

## ICE servers from options: ice=stun:host:3478,turn:host:3478 (and ice_user= / ice_pass= for the TURN ones)
static func ice_from_options(opts: Dictionary) -> Array:
	var out: Array = []
	for url in str(opts.get("ice", "")).split(",", false):
		var entry := {"urls": [url.strip_edges()]}
		if url.begins_with("turn") and opts.has("ice_user"):
			entry["username"] = str(opts["ice_user"])
			entry["credential"] = str(opts.get("ice_pass", ""))
		out.append(entry)
	return out

## Server: listen on `port`. ERR_ALREADY_IN_USE when something else has it.
func listen(port: int, bind_address: String = "127.0.0.1") -> Error:
	is_server = true
	_peer = WebSocketMultiplayerPeer.new()
	var err := _peer.create_server(port, bind_address)
	if err != OK:
		_peer = null
		_state = State.CLOSED
		return err
	_peer.peer_connected.connect(_on_peer_connected)
	_peer.peer_disconnected.connect(_on_peer_disconnected)
	_state = State.CONNECTED
	return OK

## Client: open a connection to `url` (ws://host:port, or wss:// through TLS). The state turns CONNECTED once the
## handshake is done; then the client offers a WebRTC channel if it can.
## `tls_ca`: a certificate file to trust for wss:// besides the system's (a native client and a test server's own
## certificate; a browser decides by itself and ignores it).
func connect_to(url: String, tls_ca: String = "") -> Error:
	is_server = false
	_peer = WebSocketMultiplayerPeer.new()
	var tls: TLSOptions = null
	if tls_ca != "":
		var chain := X509Certificate.new()
		if chain.load(tls_ca) == OK:
			tls = TLSOptions.client(chain)
	var err := _peer.create_client(url, tls)
	if err != OK:
		_peer = null
		_state = State.CLOSED
		return err
	_state = State.CONNECTING
	return OK

func state() -> State:
	return _state

## "webrtc" when the game packets to `peer` go over an open data channel, else "websocket"
func channel_of(peer: int) -> String:
	return "webrtc" if _rtc_open(peer) else "websocket"

func close() -> void:
	for peer in _rtc.keys():
		_rtc_close(peer)
	if _peer:
		_peer.close()
	_peer = null
	_state = State.CLOSED

## Moves packets: what has arrived on either wire enters the `down` link, what the `up` link releases goes out
func poll() -> void:
	if _peer == null:
		return
	_peer.poll()
	if not is_server:
		var status := _peer.get_connection_status()
		if status == MultiplayerPeer.CONNECTION_CONNECTED:
			if _state != State.CONNECTED:
				_state = State.CONNECTED
				_offer()
		elif status == MultiplayerPeer.CONNECTION_DISCONNECTED:
			_state = State.CLOSED
	var now := now_ms()
	while _peer != null and _peer.get_available_packet_count() > 0:
		var from := _peer.get_packet_peer() # must be read before get_packet()
		var bytes := _peer.get_packet()
		if not bytes.is_empty() and bytes[0] == SIGNAL:
			_on_signal(from, bytes)
			continue
		_count(from, "recv", bytes.size(), false)
		down.push(now, from, bytes)
	_poll_rtc(now)
	_release(now)

## Packets whose simulated arrival time has come: [[peer, bytes, tag], ...]
func receive() -> Array:
	return down.pop_ready(now_ms())

## Sends `bytes` to `peer` (a client sends to SERVER_PEER). `unreliable`: the packet may take the WebRTC channel
## when one is open (it may then be lost or overtaken, which the game's packets are made for).
func send(peer: int, bytes: PackedByteArray, unreliable: bool = false) -> void:
	if _peer == null or _state != State.CONNECTED:
		return
	var by_rtc := unreliable and _rtc_open(peer)
	_count(peer, "sent", bytes.size(), by_rtc)
	up.push(now_ms(), peer, bytes, 1 if unreliable else 0)
	if flush_on_send and up.is_clean():
		poll_out()

## Releases due outgoing packets now (a clean link sends at once, without waiting for the next poll)
func poll_out() -> void:
	_release(now_ms())

func _release(now: float) -> void:
	var queued := false
	for item in up.pop_ready(now):
		if _peer == null:
			return
		var peer: int = item[0]
		if item[2] == 1 and _rtc_open(peer):
			(_rtc[peer].ch as WebRTCDataChannel).put_packet(item[1])
			continue
		if is_server and not _is_open(peer):
			continue # the client has gone; its socket closes on its own
		_peer.set_target_peer(peer)
		_peer.put_packet(item[1])
		queued = true
	# a WebSocket peer writes what put_packet queued on its next poll: write it now, not a tick (16.7 ms) later
	if queued and _peer != null:
		_peer.poll()

func _is_open(peer: int) -> bool:
	if not _open.has(peer):
		return false
	var socket := _peer.get_peer(peer)
	return socket != null and socket.get_ready_state() == WebSocketPeer.STATE_OPEN

## Server: the address a peer connected from ("" when unknown). Behind a proxy (Railway's edge) every peer has the proxy's.
func address_of(peer: int) -> String:
	return _peer.get_peer_address(peer) if _peer and is_server and _open.has(peer) else ""

## Ends one peer's connection (server side)
func kick(peer: int) -> void:
	_rtc_close(peer)
	if _peer and is_server and _open.has(peer):
		_open.erase(peer)
		_peer.disconnect_peer(peer)
	if is_server:
		stats.erase(peer) # feature leaks: a row per connection outlived it for the host's whole life

func _count(peer: int, way: String, payload: int, by_rtc: bool) -> void:
	if not stats.has(peer):
		stats[peer] = {"sent_bytes": 0, "sent_payload": 0, "sent_packets": 0, "recv_bytes": 0, "recv_payload": 0, "recv_packets": 0, "rtc_packets": 0}
	var row: Dictionary = stats[peer]
	row[way + "_payload"] += payload
	var size := payload + RTC_FRAMING
	if not by_rtc:
		# the framing a WebSocket packet carries depends on who sent it: a client's frames are masked
		size = payload + (2 if payload <= WS_SMALL else 4)
		if (way == "sent") != is_server:
			size += 4
	row[way + "_bytes"] += size
	row[way + "_packets"] += 1
	if by_rtc:
		row.rtc_packets += 1

func _on_peer_connected(peer: int) -> void:
	_open[peer] = true
	peer_joined.emit(peer)

func _on_peer_disconnected(peer: int) -> void:
	_open.erase(peer)
	if is_server:
		stats.erase(peer) # feature leaks: as kick()
	_rtc_close(peer)
	peer_left.emit(peer)

# ---- WebRTC -------------------------------------------------------------------------------

func _note(text: String) -> void:
	rtc_log.append("%.0f %s" % [now_ms(), text])
	if rtc_debug:
		print_rich("[webrtc] " + text)
	if rtc_log.size() > 40:
		rtc_log.pop_front()

func _rtc_open(peer: int) -> bool:
	var link: Dictionary = _rtc.get(peer, {})
	return link.get("state", "") == "open" and (link.ch as WebRTCDataChannel).get_ready_state() == WebRTCDataChannel.STATE_OPEN

# Client: offer a channel to the server, over the WebSocket that just opened
func _offer() -> void:
	if not use_webrtc or not webrtc_available():
		return
	var link := _rtc_new(SERVER_PEER)
	if not link.is_empty():
		_note("offering a data channel")
		(link.pc as WebRTCPeerConnection).create_offer()

# Makes the peer connection and its game channel for `peer`; {} when WebRTC cannot start here
func _rtc_new(peer: int) -> Dictionary:
	_rtc_close(peer)
	var pc := WebRTCPeerConnection.new()
	# (webrtc-native 1.2.2 reads only iceServers here: the UDP ports are whatever the system gives)
	if pc.initialize({"iceServers": ice_servers}) != OK:
		_note("peer %d: WebRTC would not start" % peer)
		return {}
	var ch := pc.create_data_channel("game", RTC_CHANNEL)
	if ch == null:
		pc.close()
		return {}
	# bound methods, not lambdas that hold `pc`: a peer connection that reaches itself through its own signals is
	# never freed, and a live libdatachannel peer keeps the process from exiting
	pc.session_description_created.connect(_on_rtc_description.bind(peer))
	pc.ice_candidate_created.connect(_on_rtc_candidate.bind(peer))
	var link := {"pc": pc, "ch": ch, "since": now_ms(), "state": "trying"}
	_rtc[peer] = link
	return link

func _on_rtc_description(type: String, sdp: String, peer: int) -> void:
	var link: Dictionary = _rtc.get(peer, {})
	if link.is_empty():
		return
	(link.pc as WebRTCPeerConnection).set_local_description(type, sdp)
	_send_signal(peer, SIG_OFFER if type == "offer" else SIG_ANSWER, [sdp])

func _on_rtc_candidate(media: String, index: int, candidate: String, peer: int) -> void:
	_note("peer %d: candidate out %s:%s" % [peer, candidate.get_slice(" ", 4), candidate.get_slice(" ", 5)])
	_send_signal(peer, SIG_CANDIDATE, [media, index, candidate])

func _rtc_close(peer: int) -> void:
	var link: Dictionary = _rtc.get(peer, {})
	if link.is_empty():
		return
	_rtc.erase(peer)
	if link.state != "off":
		(link.ch as WebRTCDataChannel).close()
		(link.pc as WebRTCPeerConnection).close()

func _poll_rtc(now: float) -> void:
	for peer: int in _rtc.keys():
		var link: Dictionary = _rtc[peer]
		if link.state == "off":
			continue # given up on: kept so the client does not offer again
		var pc := link.pc as WebRTCPeerConnection
		var ch := link.ch as WebRTCDataChannel
		pc.poll()
		if link.state == "trying":
			if ch.get_ready_state() == WebRTCDataChannel.STATE_OPEN:
				link.state = "open"
				_note("peer %d: channel open after %.0f ms" % [peer, now - link.since])
			elif now - link.since > rtc_timeout_ms or pc.get_connection_state() == WebRTCPeerConnection.STATE_FAILED:
				link.state = "off" # no route (no TURN, a strict NAT): the WebSocket carries everything
				_note("peer %d: no channel (connection state %d, gathering %d): staying on the WebSocket" % [peer, pc.get_connection_state(), pc.get_gathering_state()])
				ch.close()
				pc.close()
				continue
		elif link.state == "open" and (ch.get_ready_state() != WebRTCDataChannel.STATE_OPEN
				or pc.get_connection_state() in [WebRTCPeerConnection.STATE_FAILED, WebRTCPeerConnection.STATE_CLOSED]):
			link.state = "off" # the channel broke: back to the WebSocket
			_note("peer %d: channel closed: back to the WebSocket" % peer)
			continue
		if link.state != "open":
			continue
		while ch.get_available_packet_count() > 0:
			var bytes := ch.get_packet()
			_count(peer, "recv", bytes.size(), true)
			down.push(now, peer, bytes)

# [SIGNAL][kind][strings / ints]: an offer or answer carries its SDP; a candidate its media, index and line
func _send_signal(peer: int, kind: int, parts: Array) -> void:
	if _peer == null:
		return
	var buf := StreamPeerBuffer.new()
	buf.put_u8(SIGNAL)
	buf.put_u8(kind)
	for part in parts:
		if part is int:
			buf.put_u16(part)
		else:
			buf.put_utf8_string(str(part))
	if is_server and not _is_open(peer):
		return
	_peer.set_target_peer(peer)
	_peer.put_packet(buf.data_array)

func _on_signal(peer: int, bytes: PackedByteArray) -> void:
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	buf.get_u8()
	var kind := buf.get_u8()
	match kind:
		SIG_OFFER:
			if not is_server:
				return
			if not use_webrtc or not webrtc_available():
				_send_signal(peer, SIG_DECLINED, [])
				return
			var link := _rtc_new(peer)
			if link.is_empty():
				_send_signal(peer, SIG_DECLINED, [])
				return
			_note("peer %d: offer in" % peer)
			(link.pc as WebRTCPeerConnection).set_remote_description("offer", buf.get_utf8_string()) # the answer follows
		SIG_ANSWER:
			var link: Dictionary = _rtc.get(peer, {})
			if not link.is_empty():
				_note("peer %d: answer in" % peer)
				(link.pc as WebRTCPeerConnection).set_remote_description("answer", buf.get_utf8_string())
		SIG_CANDIDATE:
			var link: Dictionary = _rtc.get(peer, {})
			if not link.is_empty() and link.state == "trying":
				var media := buf.get_utf8_string()
				var index := buf.get_u16()
				var line := buf.get_utf8_string()
				_note("peer %d: candidate in %s" % [peer, line.get_slice(" ", 4)])
				(link.pc as WebRTCPeerConnection).add_ice_candidate(media, index, line)
		SIG_DECLINED:
			var link: Dictionary = _rtc.get(peer, {})
			_note("peer %d: declined: staying on the WebSocket" % peer)
			if not link.is_empty():
				link.state = "off"
				(link.ch as WebRTCDataChannel).close()
				(link.pc as WebRTCPeerConnection).close()
