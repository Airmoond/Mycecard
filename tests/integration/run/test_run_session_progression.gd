extends GdUnitTestSuite

const Fixture = preload("res://tests/fixtures/battle_fixture.gd")
const WARRIOR = preload("res://characters/data/warrior.tres")
const BLOOD_SACRIFICE = preload("res://cards/data/blood_sacrifice.tres")

var _run: RunSession
var _battle: BattleSession


func before_test() -> void:
	_run = RunSession.new()
	assert_bool(_run.initialize(_linear_run(), Fixture.SEED)).is_true()
	for _round in RunDefinition.DRAFT_RARITIES:
		var candidates := _run.get_draft_candidates()
		assert_bool(candidates.is_empty()).is_false()
		var choice := BLOOD_SACRIFICE if candidates.has(BLOOD_SACRIFICE) else candidates[0]
		assert_bool(_run.choose_starting_card(choice, _run.step_token)).is_true()
	assert_int(_run.state.status).is_equal(RunState.RunStatus.IN_PROGRESS)


func after_test() -> void:
	if _battle != null:
		_battle.dispose()
		_battle = null
	_run = null


func test_only_available_nodes_with_current_token_can_start_a_battle() -> void:
	var state := _run.state
	assert_array(state.available_node_ids).is_equal(["start"])
	var start_token := _run.step_token
	var before := _progress_snapshot()
	assert_bool(_run.enter_node("missing", start_token)).is_false()
	assert_bool(_run.enter_node("boss", start_token)).is_false()
	assert_dict(_progress_snapshot()).is_equal(before)
	assert_bool(_run.get_battle_request().is_empty()).is_true()

	assert_bool(_run.enter_node("start", start_token)).is_true()
	assert_array(state.completed_node_ids).is_equal(["start"])
	assert_array(state.available_node_ids).is_equal(["fight"])
	assert_str(state.current_node_id).is_empty()
	var after_start := _progress_snapshot()
	assert_bool(_run.enter_node("start", _run.step_token)).is_false()
	assert_bool(_run.enter_node("fight", start_token)).is_false()
	assert_dict(_progress_snapshot()).is_equal(after_start)

	assert_bool(_run.enter_node("fight", _run.step_token)).is_true()
	assert_int(state.status).is_equal(RunState.RunStatus.IN_BATTLE)
	assert_str(state.current_node_id).is_equal("fight")
	assert_array(state.available_node_ids).is_empty()
	var request := _run.get_battle_request()
	assert_str(request.node_id).is_equal("fight")
	assert_str(request.battle_id).is_not_empty().is_equal(state.active_battle_id)
	assert_object(request.encounter_definition).is_same(state.get_node_encounter("fight"))
	assert_array(request.owned_cards).is_equal(state.owned_cards)
	assert_bool(state.is_invalid()).is_false()


func test_battle_result_validates_identity_and_writes_back_health_once() -> void:
	_enter_normal_battle()
	_start_requested_battle()
	# The first enemy hit takes eight HP. Blood Sacrifice then lowers the maximum by one.
	assert_bool(_battle.end_turn()).is_true()
	assert_bool(_battle.play_card(Fixture.find_card(_battle.battle_state, BLOOD_SACRIFICE))).is_true()
	var result := _win_with_strike()
	assert_int(result.player_health).is_equal(42)
	assert_int(result.player_max_health).is_equal(49)

	var invalid := BattleResult.new()
	invalid.battle_id = "stale-battle-id"
	invalid.node_id = result.node_id
	invalid.victory = true
	invalid.player_health = result.player_health
	invalid.player_max_health = result.player_max_health
	var in_battle := _progress_snapshot()
	assert_bool(_run.submit_battle_result(invalid)).is_false()
	invalid.battle_id = result.battle_id
	invalid.node_id = "boss"
	assert_bool(_run.submit_battle_result(invalid)).is_false()
	invalid.node_id = result.node_id
	invalid.player_health = 0
	assert_bool(_run.submit_battle_result(invalid)).is_false()
	assert_dict(_progress_snapshot()).is_equal(in_battle)

	assert_bool(_run.submit_battle_result(result)).is_true()
	var state := _run.state
	assert_int(state.current_health).is_equal(42)
	assert_int(state.max_health).is_equal(49)
	assert_int(state.status).is_equal(RunState.RunStatus.CHOOSING_REWARD)
	assert_str(state.active_battle_id).is_empty()
	assert_str(state.current_node_id).is_equal("fight")
	assert_array(state.completed_node_ids).is_equal(["start"])
	assert_dict(state.last_battle_result).is_equal({
		"battle_id": result.battle_id, "node_id": "fight", "victory": true,
		"player_health": 42, "player_max_health": 49,
	})
	assert_int(state.processed_battle_results.size()).is_equal(1)
	var reward := state.reward_state
	assert_str(reward.battle_id).is_equal(result.battle_id)
	assert_int(reward.remaining_rounds).is_equal(1)
	assert_int(reward.candidates.size()).is_equal(3)
	var offered := reward.candidates.duplicate()
	var after_result := _progress_snapshot()
	assert_bool(_run.submit_battle_result(result)).is_false()
	assert_dict(_progress_snapshot()).is_equal(after_result)
	assert_object(state.reward_state).is_same(reward)
	assert_array(reward.candidates).is_equal(offered)
	assert_bool(state.is_invalid()).is_false()


func test_reward_claim_updates_deck_once_and_unlocks_boss() -> void:
	_enter_normal_battle()
	var state := _run.state
	var battle_token := _run.step_token
	var in_battle := _progress_snapshot()
	assert_bool(_run.choose_reward(Fixture.STRIKE, battle_token)).is_false()
	assert_bool(_run.skip_reward(battle_token)).is_false()
	assert_dict(_progress_snapshot()).is_equal(in_battle)
	_start_requested_battle()
	assert_bool(_run.submit_battle_result(_win_with_strike())).is_true()
	var reward := state.reward_state
	var selected: CardDefinition = reward.candidates[0]
	var awaiting_reward := _progress_snapshot()
	assert_bool(_run.enter_node("boss", _run.step_token)).is_false()
	assert_bool(_run.choose_reward(selected, battle_token)).is_false()
	assert_bool(_run.choose_reward(Fixture.STRIKE, _run.step_token)).is_false()
	assert_dict(_progress_snapshot()).is_equal(awaiting_reward)
	assert_array(reward.selections).is_empty()

	var expected_deck := state.owned_cards.duplicate()
	expected_deck.append(selected)
	var reward_token := _run.step_token
	assert_bool(_run.choose_reward(selected, reward_token)).is_true()
	assert_array(state.owned_cards).is_equal(expected_deck)
	assert_int(state.status).is_equal(RunState.RunStatus.IN_PROGRESS)
	assert_object(state.reward_state).is_null()
	assert_object(state.reward_history.get("fight")).is_same(reward)
	assert_array(reward.selections).is_equal([{ "round_index": 0, "card": selected, "skipped": false }])
	assert_str(state.current_node_id).is_empty()
	assert_array(state.completed_node_ids).is_equal(["start", "fight"])
	assert_array(state.available_node_ids).is_equal(["boss"])
	var claimed := _progress_snapshot()
	assert_bool(_run.choose_reward(selected, reward_token)).is_false()
	assert_bool(_run.choose_reward(selected, _run.step_token)).is_false()
	assert_bool(_run.skip_reward(_run.step_token)).is_false()
	assert_bool(_run.enter_node("fight", _run.step_token)).is_false()
	assert_dict(_progress_snapshot()).is_equal(claimed)
	assert_bool(state.is_invalid()).is_false()

	assert_bool(_run.enter_node("boss", _run.step_token)).is_true()
	assert_array(_run.get_battle_request().owned_cards).is_equal(expected_deck)
	_start_requested_battle()
	assert_bool(_run.submit_battle_result(_win_with_strike())).is_true()
	assert_int(state.status).is_equal(RunState.RunStatus.VICTORY)
	assert_array(state.completed_node_ids).is_equal(["start", "fight", "boss"])
	assert_array(state.available_node_ids).is_empty()
	assert_object(state.reward_state).is_null()
	assert_int(state.reward_history.size()).is_equal(1)
	assert_bool(state.is_invalid()).is_false()


func test_defeat_ends_run_without_completion_or_reward() -> void:
	_enter_normal_battle()
	_start_requested_battle()
	# At 50 HP, alternating 8/12 damage without blocking defeats the player on hit six.
	for _round in range(6):
		assert_bool(_battle.end_turn()).is_true()
	var result := _battle.get_result()
	assert_object(result).is_not_null()
	if result == null:
		return
	assert_bool(result.victory).is_false()
	var state := _run.state
	var deck := state.owned_cards.duplicate()
	assert_bool(_run.submit_battle_result(result)).is_true()
	assert_int(state.status).is_equal(RunState.RunStatus.DEFEAT)
	assert_int(state.current_health).is_equal(0)
	assert_str(state.current_node_id).is_equal("fight")
	assert_str(state.active_battle_id).is_empty()
	assert_array(state.completed_node_ids).is_equal(["start"])
	assert_array(state.available_node_ids).is_empty()
	assert_array(state.owned_cards).is_equal(deck)
	assert_object(state.reward_state).is_null()
	assert_bool(state.reward_history.is_empty()).is_true()
	assert_bool(_run.get_battle_request().is_empty()).is_true()
	var defeated := _progress_snapshot()
	assert_bool(_run.submit_battle_result(result)).is_false()
	assert_bool(_run.enter_node("boss", _run.step_token)).is_false()
	assert_bool(_run.skip_reward(_run.step_token)).is_false()
	assert_dict(_progress_snapshot()).is_equal(defeated)
	assert_bool(state.is_invalid()).is_false()


func _enter_normal_battle() -> void:
	assert_bool(_run.enter_node("start", _run.step_token)).is_true()
	assert_bool(_run.enter_node("fight", _run.step_token)).is_true()


func _start_requested_battle() -> void:
	if _battle != null:
		_battle.dispose()
	var request := _run.get_battle_request()
	_battle = BattleSession.new()
	_battle.configure_context(request.battle_id, request.node_id, request.rng)
	assert_bool(_battle.start_battle(
		request.encounter_definition, request.player_definition, request.owned_cards,
		request.current_health, request.max_health, request.selected_collection
	)).is_true()


func _win_with_strike() -> BattleResult:
	assert_bool(_battle.play_card(Fixture.find_card(_battle.battle_state, Fixture.STRIKE))).is_true()
	var result := _battle.get_result()
	assert_object(result).is_not_null()
	return result


func _linear_run() -> RunDefinition:
	var encounter := Fixture.crawler_encounter(6, 10)
	var map := MapDefinition.new()
	map.map_id = "session-fixture"
	map.starting_node_ids = ["start"]
	map.nodes = [
		_node("start", MapNodeDefinition.NodeType.START, ["fight"]),
		_node("fight", MapNodeDefinition.NodeType.BATTLE, ["boss"], encounter),
		_node("boss", MapNodeDefinition.NodeType.BOSS, [], encounter),
	]
	var definition := RunDefinition.new()
	definition.run_id = "session-fixture"
	definition.character_definition = WARRIOR
	definition.map_definition = map
	definition.reward_selection_count = 1
	return definition


func _node(id: String, type: MapNodeDefinition.NodeType, next: Array[String], encounter: EncounterDefinition = null) -> MapNodeDefinition:
	var node := MapNodeDefinition.new()
	node.node_id = id
	node.display_name = id
	node.node_type = type
	node.next_node_ids = next
	node.encounter_definition = encounter
	return node


func _progress_snapshot() -> Dictionary:
	var state := _run.state
	return {
		"status": state.status,
		"token": _run.step_token,
		"current_node": state.current_node_id,
		"open_nodes": state.available_node_ids.duplicate(),
		"completed": state.completed_node_ids.duplicate(),
		"health": state.current_health,
		"max_health": state.max_health,
		"deck": state.owned_cards.duplicate(),
		"active_battle": state.active_battle_id,
		"processed": state.processed_battle_results.duplicate(),
		"last_result": state.last_battle_result,
		"reward_history": state.reward_history.duplicate(),
		"reward": state.reward_state,
		"random": state.random.run.state,
	}
