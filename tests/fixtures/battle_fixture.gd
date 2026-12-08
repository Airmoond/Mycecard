extends RefCounted

const CRAWLER = preload("res://battle/encounters/data/cave_crawler_encounter.tres")
const PLAYER = preload("res://combatants/players/data/player.tres")
const STRIKE = preload("res://cards/data/strike.tres")
const SEED: int = 12345


static func rng() -> RandomNumberGenerator:
	var source := RandomNumberGenerator.new()
	source.seed = SEED
	return source


static func crawler_encounter(enemy_health: int, cards_per_turn: int) -> EncounterDefinition:
	var encounter := CRAWLER.duplicate() as EncounterDefinition
	var enemy := CRAWLER.enemy_definition.duplicate() as EnemyDefinition
	enemy.max_health = enemy_health
	encounter.enemy_definition = enemy
	encounter.cards_per_turn = cards_per_turn
	return encounter


static func find_card(state: BattleState, definition: CardDefinition) -> CardInstance:
	for card in state.hand:
		if card.definition == definition:
			return card
	return null
