--!strict
-- Tunables shared across server + client.

local GameConfig = {}

-- Hub queue → match start.
GameConfig.QUEUE_COUNTDOWN_SECONDS = 8 -- once min players queued, count down before launch
GameConfig.MATCH_RESULTS_SECONDS = 6 -- how long results screen lingers before hub return

-- Combat — the universal Splat Gun.
GameConfig.SPLAT_GUN_DAMAGE = 18
GameConfig.SPLAT_GUN_FIRE_RATE = 0.18 -- seconds between shots
GameConfig.SPLAT_GUN_RANGE = 220
GameConfig.SPLAT_GUN_KNOCKBACK = 65

-- Health.
GameConfig.PLAYER_MAX_HEALTH = 100
GameConfig.RESPAWN_DELAY = 3

-- Tower mode.
GameConfig.TOWER_MATCH_SECONDS = 180
GameConfig.TOWER_PAD_HOLD_SECONDS = 10 -- cumulative hold target on the TOUCH GRASS pad
GameConfig.TOWER_HAZARD_DAMAGE = 12

-- Block Party mode (designed in next phase).
GameConfig.BLOCK_PARTY_FRIEND_HEALTH = 200
GameConfig.BLOCK_PARTY_FRIEND_BASE_SPEED = 6
GameConfig.BLOCK_PARTY_FRIEND_BOOST_MULT = 1.6
GameConfig.BLOCK_PARTY_PROMPT_INTERVAL = 30
GameConfig.BLOCK_PARTY_VOTE_WINDOW = 8
GameConfig.BLOCK_PARTY_BAD_ANSWER_DAMAGE = 25

-- Feed mode.
GameConfig.FEED_MATCH_SECONDS = 240
GameConfig.FEED_HYPE_PAINT_FADE_SECONDS = 25
GameConfig.FEED_TRUTH_PAINT_FADE_SECONDS = 9999 -- effectively permanent

-- Bot Hunt.
GameConfig.BOT_HUNT_MATCH_SECONDS = 300
GameConfig.BOT_HUNT_BOTS_PER_MATCH = 2

return GameConfig
