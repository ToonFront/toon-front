extends RefCounted
# The statistics dashboard's numbers, computed from the events exactly as they were sent (docs/PLAYTEST.md, "The
# eight fun numbers" and "The dashboard"). The checks use these to prove the device's counts give the right rates;
# a PostHog insight for the same number uses the same filters.
#   const FunNumbers := preload("res://tests/lib/fun_numbers.gd")

## The events in the sender's batches ([url, body] pairs), with whole numbers back as ints (JSON reads every number
## as a float; the raw bodies are checked for fractions separately)
static func events_of(batches: Array) -> Array:
	var out := []
	for batch: Array in batches:
		var parsed: Variant = JSON.parse_string(batch[1])
		if parsed is Dictionary:
			for item: Dictionary in (parsed as Dictionary).get("batch", []):
				var props := {}
				for key: String in item.get("properties", {}):
					var value: Variant = item["properties"][key]
					props[key] = int(value) if value is float and value == floorf(value) else value
				item["properties"] = props
				out.append(item)
	return out

## The UTC day number of an event's timestamp
static func day_of(event: Dictionary) -> int:
	return floori(Time.get_unix_time_from_datetime_string(str(event["timestamp"]).trim_suffix("Z")) / 86400.0)

## The events of one name whose properties hold every value in `where`
static func named(events: Array, event_name: String, where: Dictionary = {}) -> Array:
	var out := []
	for e: Dictionary in events:
		if e["event"] == event_name and where.keys().all(func(key: String) -> bool: return e["properties"].get(key) == where[key]):
			out.append(e)
	return out

static func ratio(top: int, bottom: int) -> float:
	return float(top) / bottom if bottom > 0 else -1.0

## F1: of the first launches with a first match, the share that started a second
static func second_match_rate(events: Array) -> float:
	return ratio(named(events, "match_start", {"first_session": true, "session_match": 2}).size(),
		named(events, "match_start", {"first_session": true, "session_match": 1}).size())

## F2: started matches that were finished, not quit
static func finish_rate(events: Array) -> float:
	return ratio(named(events, "match_end", {"outcome": "finished"}).size(), named(events, "match_end").size())

## F3: Results left by staying for the next match
static func stay_rate(events: Array) -> float:
	return ratio(named(events, "results_choice", {"choice": "stay"}).size(), named(events, "results_choice").size())

## F4: fun votes of 4 or 5
static func fun_share(events: Array) -> float:
	var votes := named(events, "fun_vote")
	return ratio(votes.filter(func(e: Dictionary) -> bool: return int(e["properties"]["score"]) >= 4).size(), votes.size())

## F6: of the devices whose first match was on `cohort_day`, the share that started a match on day cohort_day + n
## (n = 1: day-1 return, n = 7: day-7 return)
static func day_n_return(events: Array, cohort_day: int, n: int) -> float:
	var new := named(events, "match_start", {"new_device": true}).filter(func(e: Dictionary) -> bool: return day_of(e) == cohort_day)
	var back := named(events, "match_start", {"first_of_day": true, "day_n": str(n)}).filter(func(e: Dictionary) -> bool: return day_of(e) == cohort_day + n)
	return ratio(back.size(), new.size())

## Of the devices whose first match was on `cohort_day`, the share that came back on any of the next 7 days
static func week_return(events: Array, cohort_day: int) -> float:
	var new := named(events, "match_start", {"new_device": true}).filter(func(e: Dictionary) -> bool: return day_of(e) == cohort_day)
	# a first return is on day 1..7, so its day_n is a plain number
	var back := named(events, "match_start", {"first_return": true}).filter(func(e: Dictionary) -> bool: return day_of(e) - int(str(e["properties"]["day_n"])) == cohort_day)
	return ratio(back.size(), new.size())

## Matches started per launch that started one
static func matches_per_session(events: Array) -> float:
	return ratio(named(events, "match_start").size(), named(events, "match_start", {"session_match": 1}).size())

## Test 1: each option's share of the best-thing votes
static func best_thing_shares(events: Array) -> Dictionary:
	var votes := named(events, "best_thing_vote")
	var out := {}
	for e: Dictionary in votes:
		out[e["properties"]["choice"]] = int(out.get(e["properties"]["choice"], 0)) + 1
	for choice: String in out:
		out[choice] = float(out[choice]) / votes.size()
	return out
