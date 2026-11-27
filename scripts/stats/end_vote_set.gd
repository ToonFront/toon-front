class_name EndVoteSet
extends Resource
# The end-of-match vote's questions (data/stats/end_vote.tres), first match wins: EndVote.pick asks the first one
# whose every_nth divides the device's match count.

@export var questions: Array[VoteQuestion] = []
