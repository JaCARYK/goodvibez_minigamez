--!strict
-- Prompts for Block Party. Each prompt has 4 options; `good = true` flags the
-- responses we want the team to vote toward. Multiple options can be good or bad.
-- The team's winning answer is "good" if the option they chose is flagged good.

local PromptConfig = {}

PromptConfig.PROMPTS = {
	{
		question = "Your friend is being roasted in a group chat. You...",
		options = {
			{ text = "PILE ON THE JOKES", good = false },
			{ text = "DEFEND THEM PUBLICLY", good = true },
			{ text = "DM THEM PRIVATELY TO CHECK IN", good = true },
			{ text = "SCREENSHOT IT FOR LATER", good = false },
		},
	},
	{
		question = "Someone is mass-tagging your friend in cringe edits. You...",
		options = {
			{ text = "RESHARE FOR THE LOLS", good = false },
			{ text = "BLOCK THE ACCOUNT + REPORT", good = true },
			{ text = "ADD FRIEND TO A SUPPORTIVE DM", good = true },
			{ text = "COMMENT 'THEY HAD IT COMING'", good = false },
		},
	},
	{
		question = "Your friend got a hateful DM. They're crying. You...",
		options = {
			{ text = "TELL THEM 'DON'T BE SOFT'", good = false },
			{ text = "HELP THEM SCREENSHOT + REPORT", good = true },
			{ text = "VALIDATE + SIT WITH THEM", good = true },
			{ text = "SEND A MEME TO LIGHTEN IT", good = false },
		},
	},
	{
		question = "Someone leaks your friend's photo. You...",
		options = {
			{ text = "SAVE IT FOR JOKES", good = false },
			{ text = "MASS-REPORT THE POSTS", good = true },
			{ text = "DM A TRUSTED ADULT", good = true },
			{ text = "PRETEND YOU DIDN'T SEE", good = false },
		},
	},
	{
		question = "A bully is hounding your friend across platforms. You...",
		options = {
			{ text = "TELL THEM TO LOG OFF FOREVER", good = false },
			{ text = "HELP BLOCK + COLLECT EVIDENCE", good = true },
			{ text = "REPORT TO PLATFORM + ADULT", good = true },
			{ text = "ROAST THE BULLY HARDER", good = false },
		},
	},
	{
		question = "Friends start a group chat to talk crap. You...",
		options = {
			{ text = "JOIN AND ADD YOUR OWN ROAST", good = false },
			{ text = "LEAVE THE CHAT", good = true },
			{ text = "TELL THE TARGET WHAT'S HAPPENING", good = true },
			{ text = "SCREENSHOT + SHARE FOR CLOUT", good = false },
		},
	},
	{
		question = "An anonymous account starts spreading lies. You...",
		options = {
			{ text = "RESPOND IN THE COMMENTS", good = false },
			{ text = "REPORT + BLOCK + DOCUMENT", good = true },
			{ text = "SUPPORT THE TARGET PUBLICLY", good = true },
			{ text = "ASSUME IT MUST BE TRUE", good = false },
		},
	},
	{
		question = "Your friend is venting about online hate. You...",
		options = {
			{ text = "SAY 'IT'S NOT THAT DEEP'", good = false },
			{ text = "LISTEN WITHOUT FIXING IT", good = true },
			{ text = "REMIND THEM THEY'RE NOT ALONE", good = true },
			{ text = "TELL THEM TO TOUGHEN UP", good = false },
		},
	},
}

function PromptConfig.random(): { question: string, options: { { text: string, good: boolean } } }
	return PromptConfig.PROMPTS[math.random(1, #PromptConfig.PROMPTS)]
end

return PromptConfig
