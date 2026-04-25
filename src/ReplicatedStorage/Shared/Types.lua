--!strict
-- Shared type definitions.

export type MatchPhase = "Lobby" | "Queueing" | "Countdown" | "Match" | "Results"

export type PortalUpdate = {
	mapId: string,
	queued: { string }, -- player names
}

export type MatchStartPayload = {
	mapId: string,
	endsAt: number, -- os.time() + duration
}

export type MatchUpdatePayload = {
	mapId: string,
	score: number?,
	state: { [string]: any }?,
}

export type MatchResultsPayload = {
	mapId: string,
	headline: string,
	yourScore: number,
	highScore: number,
	beatHighScore: boolean,
}

export type PromptOption = {
	text: string,
	good: boolean,
}

export type PromptPayload = {
	id: string,
	question: string,
	options: { PromptOption },
	endsAt: number,
}

return {}
