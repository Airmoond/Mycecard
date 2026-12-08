extends GdUnitTestSuite

const Fixture = preload("res://tests/fixtures/battle_fixture.gd")
const DEFEND = preload("res://cards/data/defend.tres")
const ETERNITY = preload("res://cards/data/eternity.tres")
const FORTRESS = preload("res://cards/data/fortress.tres")
const UPPERCUT = preload("res://cards/data/uppercut.tres")
const SWORD = preload("res://cards/data/bloodthirsty_sword.tres")

var _session: BattleSession


func before_test() -> void:
	_session = BattleSession.new()
	_session.configure_context("turn-battle", "turn-node", Fixture.rng())


func after_test() -> void:
	_session.dispose()
	_session = null


func test_end_turn_discards_unplayed_cards_and_resumes_after_enemy_action() -> void:
	_start([Fixture.STRIKE, DEFEND, ETERNITY, Fixture.STRIKE])
	var state := _session.battle_state
	var retained := Fixture.find_card(state, ETERNITY)
	var strike := Fixture.find_card(state, Fixture.STRIKE)
	assert_bool(_session.play_card(strike)).is_true()
	assert_bool(_session.play_card(Fixture.find_card(state, DEFEND))).is_true()
	assert_int(state.current_available_energy).is_equal(1)
	assert_str(state.enemy_state.current_action.action_id).is_equal("attack_8")
	assert_bool(_session.can_end_turn()).is_true()
	var unplayed: Array[CardInstance] = state.hand.duplicate()
	unplayed.erase(retained)
	assert_int(unplayed.size()).is_equal(1)

	# Read the intermediate piles before the next draw reshuffles the discard pile.
	var observed: Array[Dictionary] = []
	_session.actual_result.connect(func(event: BattleEvent) -> void:
		if event.source_id == &"enemy" and event.target_id == &"player" and event.kind == &"strike_hit":
			var before := _snapshot(state)
			observed.append({
				"before": before,
				"loss": event.amount,
				"rejection": _session.player_operation_failure(),
				"accepted": [_session.end_turn(), _session.play_card(retained), _session.attack_with_weapon()],
				"after": _snapshot(state),
			})
	)

	assert_bool(_session.end_turn()).is_true()
	assert_int(observed.size()).is_equal(1)
	if not observed.is_empty():
		var during_enemy := observed[0]
		assert_int(during_enemy.before.phase).is_equal(BattleState.BattlePhase.ENEMY_TURN)
		assert_array(during_enemy.before.hand).is_equal([retained])
		assert_bool(during_enemy.before.discard.has(unplayed[0])).is_true()
		assert_int(during_enemy.loss).is_equal(3)
		assert_str(str(during_enemy.rejection)).is_equal("busy")
		assert_array(during_enemy.accepted).is_equal([false, false, false])
		assert_dict(during_enemy.after).is_equal(during_enemy.before)
	assert_int(state.player_state.current_health).is_equal(47)
	assert_int(state.current_phase).is_equal(BattleState.BattlePhase.PLAYER_TURN)
	assert_int(state.current_turn_number).is_equal(2)
	assert_int(state.current_available_energy).is_equal(3)
	assert_str(state.enemy_state.current_action.action_id).is_equal("attack_12")
	assert_bool(state.hand.has(retained)).is_true()
	assert_bool(state.is_invalid_battle()).is_false()


func test_round_end_ticks_player_debuffs_but_preserves_new_enemy_debuffs_once() -> void:
	var encounter := Fixture.crawler_encounter(30, 5)
	var debuff := EnemyActionDefinition.new()
	debuff.action_id = "debuff"
	debuff.intent_text = "Apply Weak and Vulnerable"
	debuff.effects = [
		_effect(CombatEffectDefinition.EffectType.APPLY_WEAK, CombatEffectDefinition.TargetType.OPPONENT, 2),
		_effect(CombatEffectDefinition.EffectType.APPLY_VULNERABLE, CombatEffectDefinition.TargetType.OPPONENT, 2),
	]
	var guard := EnemyActionDefinition.new()
	guard.action_id = "guard"
	guard.intent_text = "Guard"
	guard.effects = [_effect(CombatEffectDefinition.EffectType.BLOCK, CombatEffectDefinition.TargetType.SELF, 1)]
	var second_guard := guard.duplicate() as EnemyActionDefinition
	second_guard.action_id = "second_guard"
	encounter.enemy_definition.action_pattern = [debuff, guard, second_guard]
	_start([UPPERCUT], encounter)
	var state := _session.battle_state

	assert_bool(_session.play_card(Fixture.find_card(state, UPPERCUT))).is_true()
	assert_array([state.enemy_state.weak_turns, state.enemy_state.vulnerable_turns]).is_equal([1, 1])
	assert_bool(_session.end_turn()).is_true()
	assert_array([state.enemy_state.weak_turns, state.enemy_state.vulnerable_turns]).is_equal([0, 0])
	assert_array([state.player_state.weak_turns, state.player_state.vulnerable_turns]).is_equal([2, 2])
	assert_bool(_session.end_turn()).is_true()
	assert_array([state.player_state.weak_turns, state.player_state.vulnerable_turns]).is_equal([1, 1])
	assert_bool(_session.end_turn()).is_true()
	assert_array([state.player_state.weak_turns, state.player_state.vulnerable_turns]).is_equal([0, 0])
	assert_bool(state.is_invalid_battle()).is_false()


func test_unused_block_at_next_turn(
	retains: bool, expected_block: int, _test_parameters := [[false, 0], [true, 2]]
) -> void:
	# Leave two block after the eight-damage attack in both cases, within the energy limit.
	var stronger_defend := DEFEND.duplicate() as CardDefinition
	var block := DEFEND.effects[0].duplicate() as CombatEffectDefinition
	block.amount = 10
	stronger_defend.effects = [block]
	_start([stronger_defend, FORTRESS])
	var state := _session.battle_state
	if retains:
		assert_bool(_session.play_card(Fixture.find_card(state, FORTRESS))).is_true()
	assert_bool(_session.play_card(Fixture.find_card(state, stronger_defend))).is_true()
	assert_int(state.player_state.current_block).is_equal(10)

	assert_bool(_session.end_turn()).is_true()
	assert_int(state.player_state.current_health).is_equal(50)
	assert_int(state.player_state.current_block).is_equal(expected_block)
	assert_int(state.current_turn_number).is_equal(2)
	assert_bool(state.is_invalid_battle()).is_false()


func test_lethal_enemy_attack_finishes_once_and_rejects_player_commands() -> void:
	_start([SWORD, ETERNITY], Fixture.CRAWLER, 8)
	var state := _session.battle_state
	var retained := Fixture.find_card(state, ETERNITY)
	assert_bool(_session.play_card(Fixture.find_card(state, SWORD))).is_true()
	assert_bool(_session.can_play_card(retained)).is_true()
	assert_bool(_session.can_attack_with_weapon()).is_true()
	var results: Array[BattleResult] = []
	_session.battle_finished.connect(func(result: BattleResult) -> void: results.append(result))

	assert_bool(_session.end_turn()).is_true()
	var result := _session.get_result()
	assert_object(result).is_not_null()
	if result == null:
		return
	assert_bool(result.victory).is_false()
	assert_str(result.battle_id).is_equal("turn-battle")
	assert_str(result.node_id).is_equal("turn-node")
	assert_int(result.player_health).is_equal(0)
	assert_int(result.player_max_health).is_equal(50)
	assert_int(state.player_state.current_health).is_equal(0)
	assert_int(state.current_phase).is_equal(BattleState.BattlePhase.FINISHED)
	assert_int(state.current_turn_number).is_equal(1)
	assert_str(state.enemy_state.current_action.action_id).is_equal("attack_8")
	assert_array(results).is_equal([result])

	var finished := _snapshot(state)
	assert_bool(_session.end_turn()).is_false()
	assert_bool(_session.play_card(retained)).is_false()
	assert_bool(_session.attack_with_weapon()).is_false()
	assert_str(str(_session.player_operation_failure())).is_equal("finished")
	assert_bool(_session.check_battle_result()).is_true()
	assert_object(_session.get_result()).is_same(result)
	assert_array(results).is_equal([result])
	assert_dict(_snapshot(state)).is_equal(finished)
	assert_bool(state.is_invalid_battle()).is_false()


func test_prepared_battle_cannot_end_turn_before_activation() -> void:
	assert_bool(_session.prepare(Fixture.CRAWLER, Fixture.PLAYER, [Fixture.STRIKE], 50, 50)).is_true()
	var state := _session.battle_state
	var before := _snapshot(state)
	assert_int(state.current_phase).is_equal(BattleState.BattlePhase.SETUP)
	assert_str(str(_session.player_operation_failure())).is_equal("not_started")
	assert_bool(_session.end_turn()).is_false()
	assert_dict(_snapshot(state)).is_equal(before)
	assert_object(_session.get_result()).is_null()
	assert_bool(_session.activate()).is_true()
	assert_int(state.current_turn_number).is_equal(1)


func _start(deck: Array[CardDefinition], encounter: EncounterDefinition = Fixture.CRAWLER, health: int = 50) -> void:
	assert_bool(_session.start_battle(encounter, Fixture.PLAYER, deck, health, 50)).is_true()


func _effect(type: CombatEffectDefinition.EffectType, target: CombatEffectDefinition.TargetType, amount: int) -> CombatEffectDefinition:
	var effect := CombatEffectDefinition.new()
	effect.effect_type = type
	effect.target_type = target
	effect.amount = amount
	return effect


func _snapshot(state: BattleState) -> Dictionary:
	return {
		"phase": state.current_phase,
		"turn": state.current_turn_number,
		"energy": state.current_available_energy,
		"hp": state.player_state.current_health,
		"block": state.player_state.current_block,
		"enemy_hp": state.enemy_state.current_health,
		"intent": state.enemy_state.current_action,
		"hand": state.hand.duplicate(),
		"draw": state.draw_pile.duplicate(),
		"discard": state.discard_pile.duplicate(),
		"weapon_available": state.weapon_attack_available,
	}
