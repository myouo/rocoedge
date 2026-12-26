"""Run Godot checks with script existence, log errors and success markers enforced."""

import json
import os
import re
import signal
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path


REPO = Path(__file__).resolve().parents[3]
PROJECT = REPO / "heads/roco_edge"
CARGO_WORKSPACE = REPO
SYNTHETIC_AUTH_CHECKS = frozenset({
    "check_auth_notification_ownership.gd",
    "check_replay_real_recording_transport.gd",
    "check_replay_combat_audio_transport.gd",
    "check_replay_private_old_recording.gd",
})
SYNTHETIC_AUTH_DATA_ENV = "ROCOEDGE_STARTUP_CHECK_DATA_DIR"
EXTERNAL_INPUT_CHECKS = {
    "check_live_official_catalog.gd": ("ROCOEDGE_OFFICIAL_CATALOG_LIVE",),
    "check_combat_long_session_soak.gd": ("ROCOEDGE_SOAK_SECONDS", "ROCOEDGE_SOAK_OUTPUT"),
    "check_gaf_recorded_death.gd": ("ROCOEDGE_DEATH_REPLAY_PLAN_DIR",),
    "check_replay_private_old_recording.gd": ("ROCOEDGE_REAL_RECORDING_PATH",),
    "check_combat_recorded_skill_receipt_chain.gd": (
        "ROCOEDGE_ACTUAL_PRESENTATION_JSON",
        "ROCOEDGE_ACTUAL_PRESENTATION_SHA256",
        "ROCOEDGE_SOURCE_MODE_LABEL",
        "ROCOEDGE_P0_NATIVE_SHA256",
    ),
}
GODOT_EVIDENCE_DIR_ENV = "ROCOEDGE_GODOT_EVIDENCE_DIR"
LAUNCH_ARGUMENTS = {
    "check_ui_launch_mobile.gd": ["--ui=mobile", "--emulate-touch"],
    "check_ui_launch_desktop.gd": ["--ui=mobile", "--ui=desktop"],
}
# This regression covers warning-only failures, so an OK marker alone is insufficient.
WARNING_FREE_CHECKS = frozenset({
    "check_bag_binding_lifecycle.gd",
    "check_quick_combat_refresh.gd",
    "check_root_exit_lifecycle.gd",
    "check_root_window_close.gd",
    "check_root_back.gd",
    "check_shell_back.gd",
    # Loader records retained at shutdown only produce an ObjectDB warning.
    "check_shell_lazy_windows.gd",
    "check_back_owners.gd",
    "check_bag_back_refresh.gd",
    # Boot compiles the entry's scripts on the main thread before the threaded
    # load; a worker-side compile leaks loader records at engine exit.
    "check_boot_close_load.gd",
    "check_boot_handoff.gd",
    # Verified finite-selector repairs are info-level, once per asset; this check
    # binds the same repaired pet twice and must stay free of compatibility warnings.
    "check_gaf_compatibility.gd",
})
# Headless must be quiet. Xvfb can warn about XIM and V-Sync, but a
# leaked ObjectDB instance is a test failure with either display driver.
EXIT_LEAK_CHECKS = frozenset({
    "check_authored_scenes.gd",
    "check_desktop_combat_inspector.gd",
})
HEADLESS = {
    "check_memory_pressure.gd": "MEMORY_PRESSURE_OK",
    "check_battle_idle_warmup.gd": "BATTLE_IDLE_WARMUP_OK",
    "check_desktop_digest_history.gd": "DESKTOP_DIGEST_HISTORY_OK",
    "check_combat_ready_retirement.gd": "COMBAT_READY_RETIREMENT_OK",
    "check_live_official_catalog.gd": "LIVE_OFFICIAL_CATALOG_OK",
    "check_desktop_preparation_fidelity.gd": "DESKTOP_PREPARATION_FIDELITY_OK",
    "check_desktop_preparation.gd": "DESKTOP_PREPARATION_OK",
    "check_state_preparation_presets.gd": "STATE_PREPARATION_PRESETS_OK",
    "check_combat_pet_hp.gd": "COMBAT_PET_HP_OK",
    "check_mobile_quick_actions.gd": "MOBILE_QUICK_ACTIONS_OK",
    "check_mobile_state_preparation.gd": "MOBILE_STATE_PREPARATION_OK",
    "check_ui_launch.gd": "UI_LAUNCH_OK",
    "check_ui_launch_mobile.gd": "UI_LAUNCH_OK",
    "check_ui_launch_desktop.gd": "UI_LAUNCH_OK",
    "check_offline_acceptance.gd": "OFFLINE_ACCEPTANCE_READY",
    "check_game_surface_plan.gd": "GAME_SURFACE_PLAN_OK",
    "check_game_pet_routes.gd": "GAME_PET_ROUTES_OK",
    "check_startup_compile_graph.gd": "STARTUP_COMPILE_GRAPH_OK",
    "check_root_exit_lifecycle.gd": "ROOT_EXIT_LIFECYCLE_OK",
    "check_boot_close_load.gd": "BOOT_CLOSE_LOAD_OK",
    "check_boot_handoff.gd": "BOOT_HANDOFF_OK",
    "check_root_window_close.gd": "ROOT_WINDOW_CLOSE_OK",
    "check_window_sizing.gd": "WINDOW_SIZING_OK",
    "check_display_pacing.gd": "DISPLAY_PACING_OK",
    "check_display_preferences_persistence.gd": "DISPLAY_PREFERENCES_PERSISTENCE_OK",
    "check_preferences_failure_state.gd": "PREFERENCES_FAILURE_STATE_OK",
    "check_window_title.gd": "WINDOW_TITLE_OK",
    "check_scene_pool.gd": "SCENE_POOL_OK",
    "check_view_slot.gd": "VIEW_SLOT_OK",
    "check_root_back.gd": "ROOT_BACK_OK",
    "check_shell_back.gd": "SHELL_BACK_OK",
    "check_shell_series_gate.gd": "SHELL_SERIES_GATE_OK",
    "check_shell_lazy_windows.gd": "SHELL_LAZY_WINDOWS_OK",
    "check_shell_window_warm.gd": "SHELL_WINDOW_WARM_OK",
    "check_back_owners.gd": "BACK_OWNERS_OK",
    "check_bag_effort_targets.gd": "BAG_EFFORT_TARGETS_OK",
    "check_bag_quantity_controls.gd": "BAG_QUANTITY_CONTROLS_OK",
    "check_combat_opening_admission.gd": "COMBAT_OPENING_ADMISSION_OK",
    "check_storage_navigation.gd": "STORAGE_NAVIGATION_OK",
    "check_android_qq_return.gd": "ANDROID_QQ_RETURN_OK",
    "check_bloodline_awakening.gd": "BLOODLINE_AWAKENING_OK",
    "check_combat_log_order.gd": "COMBAT_LOG_ORDER_OK",
    "check_expanded_log_history.gd": "EXPANDED_LOG_HISTORY_OK",
    "check_log_layout_lifecycle.gd": "LOG_LAYOUT_LIFECYCLE_OK",
    "check_combat_log_incremental.gd": "COMBAT_LOG_INCREMENTAL_OK",
    "check_ladder_rule_overlay.gd": "LADDER_RULE_OVERLAY_OK",
    "check_mixed_media_uploads.gd": "MIXED_MEDIA_UPLOADS_OK",
    "check_media_resource_ownership.gd": "MEDIA_RESOURCE_OWNERSHIP_OK",
    "check_ladder_history_actions.gd": "LADDER_HISTORY_ACTIONS_OK",
    "check_series_panels.gd": "SERIES_PANELS_OK",
    "check_fix_temper.gd": "FIX_TEMPER_OK",
    "check_bag_training_completion.gd": "BAG_TRAINING_COMPLETION_OK",
    "check_yuxie_marks.gd": "YUXIE_MARKS_OK",
    "check_home_decorations_images.gd": "HOME_DECORATIONS_IMAGES_OK",
    "check_inspector_cell_layout.gd": "INSPECTOR_CELL_LAYOUT_OK",
    "check_startup_ui_resources.gd": "STARTUP_UI_RESOURCES_OK",
    "check_deferred_ui_images.gd": "DEFERRED_UI_IMAGES_OK",
    "check_image_admission_recovery.gd": "IMAGE_ADMISSION_RECOVERY_OK",
    "check_loading_art_handoff.gd": "LOADING_ART_HANDOFF_OK",
    "check_combat_committed_pet_preparation.gd": "COMBAT_COMMITTED_PET_PREPARATION_OK",
    "check_gaf_bundle_revalidation.gd": "GAF_BUNDLE_REVALIDATION_OK",
    "check_combat_mark_composition.gd": "COMBAT_MARK_COMPOSITION_OK",
    "check_combat_marks.gd": "COMBAT_MARKS_OK",
    "check_pandora_marks.gd": "PANDORA_MARKS_OK",
    "check_combat_mark_visibility.gd": "COMBAT_MARK_VISIBILITY_OK",
    "check_updater.gd": "UPDATER_OK",
    "check_startup_declaration.gd": "STARTUP_DECLARATION_OK",
    "check_bag_attribute_bonuses.gd": "BAG_ATTRIBUTE_BONUSES_OK",
    "check_bag_training_admission.gd": "BAG_TRAINING_ADMISSION_OK",
    "check_request_admission.gd": "REQUEST_ADMISSION_OK",
    "check_bag_talent_refresh.gd": "BAG_TALENT_REFRESH_OK",
    "check_bag_paradise_cultivation.gd": "BAG_PARADISE_OK",
    "check_bag_intimacy_allocation.gd": "BAG_INTIMACY_ALLOCATION_OK",
    "check_quick_combat_refresh.gd": "QUICK_COMBAT_REFRESH_OK",
    "check_bag_binding_lifecycle.gd": "BAG_BINDING_LIFECYCLE_OK",
    "check_bag_back_refresh.gd": "BAG_BACK_REFRESH_OK",
    "check_bag_role_qualification.gd": "BAG_ROLE_QUALIFICATION_OK",
    "check_free_pvp_invitation.gd": "FREE_PVP_INVITATION_OK",
    "check_pet_page_invite_input.gd": "PET_PAGE_INVITE_INPUT_OK",
    "check_combat_playback_cancellation_native.gd": "COMBAT_PLAYBACK_CANCELLATION_NATIVE_OK",
    "check_combat_immunity_feedback.gd": "COMBAT_IMMUNITY_FEEDBACK_OK",
    "check_combat_capture_playback.gd": "COMBAT_CAPTURE_PLAYBACK_OK",
    "check_combat_operation_receipts.gd": "COMBAT_OPERATION_RECEIPTS_OK",
    "check_combat_live_escape.gd": "COMBAT_LIVE_ESCAPE_OK",
    "check_combat_escape_playback.gd": "COMBAT_ESCAPE_PLAYBACK_OK",
    "check_combat_switch_handoff.gd": "COMBAT_SWITCH_HANDOFF_OK",
    "check_combat_hover_ownership.gd": "COMBAT_HOVER_OWNERSHIP_OK",
    "check_combat_action_error.gd": "COMBAT_ACTION_ERROR_OK",
    "check_combat_action_scope_waiting.gd": "COMBAT_ACTION_SCOPE_WAITING_OK",
    "check_combat_modal_surfaces.gd": "COMBAT_MODAL_SURFACES_OK",
    "check_combat_countdown.gd": "COMBAT_COUNTDOWN_OK",
    "check_combat_stage_exit_lifecycle.gd": "COMBAT_STAGE_EXIT_LIFECYCLE_OK",
    "check_combat_stage_quit_lifecycle.gd": "COMBAT_STAGE_QUIT_LIFECYCLE_OK",
    "check_combat_escape.gd": "COMBAT_ESCAPE_OK",
    "check_combat_item_pager.gd": "COMBAT_ITEM_PAGER_OK",
    "check_combat_control_masks.gd": "COMBAT_CONTROL_MASKS_OK",
    "check_combat_capture_hints.gd": "COMBAT_CAPTURE_HINTS_OK",
    "check_combat_control_source.gd": "COMBAT_CONTROL_SOURCE_OK",
    "check_combat_content_hover.gd": "COMBAT_CONTENT_HOVER_OK",
    "check_bag_equipment_confirmation.gd": "BAG_EQUIPMENT_CONFIRMATION_OK",
    "check_bag_equipment_filters.gd": "BAG_EQUIPMENT_FILTERS_OK",
    "check_bag_inventory_hover.gd": "BAG_INVENTORY_HOVER_OK",
    "check_bag_quick_equip.gd": "BAG_QUICK_EQUIP_OK",
    "check_touch_scroll.gd": "TOUCH_SCROLL_OK",
    "check_tool_notification.gd": "TOOL_NOTIFICATION_OK",
    "check_inspector_incremental.gd": "INSPECTOR_INCREMENTAL_OK",
    "check_inspector_switching.gd": "INSPECTOR_SWITCHING_OK",
    "check_inspector_bloodline_hover.gd": "INSPECTOR_BLOODLINE_HOVER_OK",
    "check_ui_refresh.gd": "UI_REFRESH_OK",
    "check_quick_action_feedback.gd": "QUICK_ACTION_FEEDBACK_OK",
    "check_inspector_shortcuts.gd": "INSPECTOR_SHORTCUTS_OK",
    "check_quick_roster_notifications.gd": "QUICK_ROSTER_NOTIFICATIONS_OK",
    "check_desktop_tools.gd": "DESKTOP_TOOLS_OK",
    "check_ui_text_sampling.gd": "UI_TEXT_SAMPLING_OK",
    "check_background_opacity.gd": "BACKGROUND_OPACITY_OK",
    "check_combat_music_preferences.gd": "COMBAT_MUSIC_PREFERENCES_OK",
    "check_pet_model_pack_settings.gd": "PET_MODEL_PACK_SETTINGS_OK",
    "check_pet_model_pack_import.gd": "PET_MODEL_PACK_IMPORT_OK",
    "check_background_sources.gd": "BACKGROUND_SOURCES_OK",
    "check_desktop_shell_settings.gd": "DESKTOP_SHELL_SETTINGS_OK",
    "check_prepared_images.gd": "PREPARED_IMAGES_OK",
    "check_replay_role_previews.gd": "REPLAY_ROLE_PREVIEWS_OK",
    "check_replay_details.gd": "REPLAY_DETAILS_OK",
    "check_replay_mirror.gd": "REPLAY_MIRROR_OK",
    "check_replay_skill_click.gd": "REPLAY_SKILL_CLICK_OK",
    "check_replay_controls_input.gd": "REPLAY_CONTROLS_INPUT_OK",
    "check_replay_return_handoff.gd": "REPLAY_RETURN_HANDOFF_OK",
    "check_host_signal_contract.gd": "HOST_SIGNAL_CONTRACT_OK",
    "check_host_asset_request_routing.gd": "HOST_ASSET_REQUEST_ROUTING_OK",
    "check_replay_opening_preparation.gd": "REPLAY_OPENING_PREPARATION_OK",
    "check_recordings.gd": "RECORDINGS_OK",
    "check_recording_transfers.gd": "RECORDING_TRANSFERS_OK",
    "check_font_subsets.gd": "FONT_SUBSETS_OK",
    "check_quick_actions.gd": "QUICK_ACTIONS_OK",
    "check_recovery_sync.gd": "RECOVERY_SYNC_OK",
    "check_auth_notification_ownership.gd": "AUTH_NOTIFICATION_OWNERSHIP_OK",
    "check_auth_startup.gd": "AUTH_STARTUP_OK",
    "check_auth_dialog.gd": "AUTH_DIALOG_OK",
    "check_account_api.gd": "ACCOUNT_API_OK",
    "check_login_conflict.gd": "LOGIN_CONFLICT_OK",
    "check_session_disconnect.gd": "SESSION_DISCONNECT_OK",
    "check_disconnect_home.gd": "DISCONNECT_HOME_OK",
    "check_session_navigation_confirmation.gd": "SESSION_NAVIGATION_CONFIRMATION_OK",
    "check_idle_protection_dialog.gd": "IDLE_PROTECTION_DIALOG_OK",
    "check_server_entry.gd": "SERVER_ENTRY_OK",
    "check_server_prefab_projection.gd": "SERVER_PREFAB_PROJECTION_OK",
    "check_combat_client.gd": "COMBAT_CLIENT_OK",
    "check_combat_controls.gd": "COMBAT_CONTROLS_OK",
    "check_combat_weather.gd": "COMBAT_WEATHER_OK",
    "check_combat_source_lookahead.gd": "COMBAT_SOURCE_LOOKAHEAD_OK",
    "check_replay_zero_wait.gd": "REPLAY_ZERO_WAIT_OK",
    "check_combat_dtos.gd": "COMBAT_DTOS_OK",
    "check_combat_locked_enhances.gd": "COMBAT_LOCKED_ENHANCES_OK",
    "check_combat_native_refresh.gd": "COMBAT_NATIVE_REFRESH_OK",
    "check_combat_item_api.gd": "COMBAT_ITEM_API_OK",
    "check_combat_stage.gd": "COMBAT_STAGE_OK",
    "check_flash_battle_style.gd": "FLASH_BATTLE_STYLE_OK",
    "check_combat_stage_interaction.gd": "COMBAT_STAGE_INTERACTION_OK",
    "check_combat_controlled_round_boundary.gd": "COMBAT_CONTROLLED_ROUND_BOUNDARY_OK",
    "check_combat_log.gd": "COMBAT_LOG_OK",
    "check_combat_log_digest.gd": "COMBAT_LOG_DIGEST_OK",
    "check_combat_property_tips.gd": "COMBAT_PROPERTY_TIPS_OK",
    "check_combat_pet_tooltip.gd": "COMBAT_PET_TOOLTIP_OK",
    "check_official_frontend.gd": "OFFICIAL_FRONTEND_OK",
    "check_official_system_panel.gd": "OFFICIAL_SYSTEM_PANEL_OK",
    "check_official_spirit_book.gd": "OFFICIAL_SPIRIT_BOOK_OK",
    "check_official_mail.gd": "OFFICIAL_MAIL_OK",
    "check_official_shop.gd": "OFFICIAL_SHOP_OK",
    "check_official_market.gd": "OFFICIAL_MARKET_OK",
    "check_catalog_pricing.gd": "CATALOG_PRICING_OK",
    "check_spirit_intimacy.gd": "SPIRIT_INTIMACY_OK",
    "check_catalog_model.gd": "CATALOG_MODEL_OK",
    "check_wallet_balance.gd": "WALLET_BALANCE_OK",
    "check_official_gift_center.gd": "OFFICIAL_GIFT_CENTER_OK",
    "check_official_gift_consumption.gd": "OFFICIAL_GIFT_CONSUMPTION_OK",
    "check_official_gift_daily_login.gd": "OFFICIAL_GIFT_DAILY_LOGIN_OK",
    "check_guardian_pet.gd": "GUARDIAN_PET_OK",
    "check_official_gift_online_time.gd": "OFFICIAL_GIFT_ONLINE_TIME_OK",
    "check_memory_challenge_window.gd": "MEMORY_CHALLENGE_WINDOW_OK",
    "check_shell_memory_gate.gd": "SHELL_MEMORY_GATE_OK",
    "check_official_system_runtime.gd": "OFFICIAL_SYSTEM_RUNTIME_OK",
    "check_combat_gaf_presenter.gd": "COMBAT_GAF_PRESENTER_OK",
    "check_combat_opening_preparation.gd": "COMBAT_OPENING_PREPARATION_OK",
    "check_combat_shared_ball_preparation.gd": "COMBAT_SHARED_BALL_OPENING_OK",
    "check_combat_shared_ball_pressure.gd": "COMBAT_SHARED_BALL_PRESSURE_OK",
    "check_combat_number_warmup.gd": "COMBAT_NUMBER_WARMUP_OK",
    "check_gaf_shader_warmup.gd": "GAF_SHADER_WARMUP_OK",
    "check_combat_form_preload.gd": "COMBAT_FORM_PRELOAD_OK",
    "check_combat_cache_refusal.gd": "COMBAT_CACHE_REFUSAL_OK",
    "check_combat_optional_refusal.gd": "COMBAT_OPTIONAL_REFUSAL_OK",
    "check_combat_active_gaf_binding.gd": "COMBAT_ACTIVE_GAF_BINDING_OK",
    "check_combat_resource_priority.gd": "COMBAT_RESOURCE_PRIORITY_OK",
    "check_combat_resource_intent_order.gd": "COMBAT_RESOURCE_INTENT_ORDER_OK",
    "check_combat_entry_only_target_preload.gd": "COMBAT_ENTRY_ONLY_TARGET_PRELOAD_OK",
    "check_combat_timing.gd": "COMBAT_TIMING_OK",
    "check_combat_startup.gd": "COMBAT_STARTUP_OK",
    "check_combat_media_receipts.gd": "COMBAT_MEDIA_RECEIPTS_OK",
    "check_combat_hover.gd": "COMBAT_HOVER_OK",
    "check_ladder_completion.gd": "LADDER_COMPLETION_OK",
    "check_ladder_score_exchange.gd": "LADDER_SCORE_EXCHANGE_OK",
    "check_ladder_workflow.gd": "LADDER_WORKFLOW_OK",
    "check_ladder_prefab_alignment.gd": "LADDER_PREFAB_ALIGNMENT_OK",
    "check_ladder_native_requests.gd": "LADDER_NATIVE_REQUESTS_OK",
    "check_ladder_season_reward.gd": "LADDER_SEASON_REWARD_OK",
    "check_storage_exchange_flow.gd": "STORAGE_EXCHANGE_FLOW_OK",
    "check_storage_transfer_state.gd": "STORAGE_TRANSFER_STATE_OK",
    "check_runtime_host.gd": "RUNTIME_HOST_OK",
    "check_diagnostics.gd": "DIAGNOSTICS_OK",
    "check_combat_diagnostics.gd": "COMBAT_DIAGNOSTICS_OK",
    "check_combat_input_ownership.gd": "COMBAT_INPUT_OWNERSHIP_OK",
    "check_input_gate.gd": "INPUT_GATE_OK",
    "check_desktop_combat_inspector.gd": "DESKTOP_COMBAT_INSPECTOR_OK",
    "check_combat_inspector_community.gd": "COMBAT_INSPECTOR_COMMUNITY_OK",
    "check_desktop_digest_icon_requests.gd": "DESKTOP_DIGEST_ICON_REQUESTS_OK",
    "check_persistent_combat_settings.gd": "PERSISTENT_COMBAT_SETTINGS_OK",
    "check_desktop_workspace.gd": "DESKTOP_WORKSPACE_OK",
    "check_free_pvp_sync.gd": "FREE_PVP_SYNC_OK",
    "check_asset_cache.gd": "ASSET_CACHE_OK",
    "check_gaf_bundle_cache.gd": "GAF_BUNDLE_CACHE_OK",
    "check_combat_shared_effect_preload.gd": "COMBAT_SHARED_EFFECT_PRELOAD_OK",
    "check_h5_combat_effects.gd": "H5_COMBAT_EFFECTS_OK",
    "check_authored_scenes.gd": "AUTHORED_SCENES_OK",
    "check_shell_action_contract.gd": "SHELL_ACTION_CONTRACT_OK",
    # A direct replay hides the library window while the stage open is pending;
    # idle reclamation must treat the visible reader as engaged.
    "check_recording_idle_reclaim.gd": "RECORDING_IDLE_RECLAIM_OK",
    "check_recording_session_lifecycle.gd": "RECORDING_SESSION_LIFECYCLE_OK",
    "check_exported_layout.gd": "EXPORTED_LAYOUT_OK",
    "check_official_battle_sources.gd": "OFFICIAL_BATTLE_SOURCES_OK",
    "check_battle_loading.gd": "BATTLE_LOADING_OK",
    "check_battle_entry_cover.gd": "BATTLE_ENTRY_COVER_OK",
    "check_combat_loading_intro_warm.gd": "COMBAT_LOADING_INTRO_WARM_OK",
    # The three lifecycle checks the README used to list by hand. They were only ever
    # run when someone remembered to; all three pass repeatedly now, so they belong in
    # the gate. check_storage_lifecycle.gd was the holdout: it failed on "Explicit
    # image retry did not start a new request" until official_remote_image.gd's
    # retry_failed() stopped leaving the auto-retry's `_waiting_for_slot` latch set.
    "check_storage_lifecycle.gd": "STORAGE_LIFECYCLE_OK",
    # The bloodline chooser hides thirty-five asset slots on every close, and a
    # player opens it far more often than they use it. This pins the half of the
    # slot contract that a hide depends on: hand the download back, keep the
    # identity, so the return trip is a re-show rather than a re-decode.
    "check_bloodline_lifecycle.gd": "BLOODLINE_LIFECYCLE_OK",
    "check_storage_filters.gd": "STORAGE_FILTERS_OK",
    "check_storage_pointer_routing.gd": "STORAGE_POINTER_ROUTING_OK",
    "check_storage_skin_options.gd": "STORAGE_SKIN_OPTIONS_OK",
    "check_bag_interaction_commands.gd": "BAG_INTERACTION_COMMANDS_OK",
    "check_bag_skill_chooser_modes.gd": "BAG_SKILL_CHOOSER_MODES_OK",
    # Five more that existed but nothing ran. "Nobody calls it" is not evidence that a
    # check is worthless -- it is evidence that its subject is unguarded. Each covered a
    # real boundary (the prepared-GAF cache, the artifact's retry after a cache clear,
    # the typed pet facade, the result panel's recovery lock, the artwork hit test), so
    # they run here instead of being deleted.
    #
    # check_auth_qr_live.gd is deliberately absent and must stay out: it calls
    # begin_qr_login against the real auth service, so registering it would make the
    # gate consume a live login. It stays a manual smoke test.
    "check_pet_api.gd": "PET_API_OK",
    "check_live_pet_names.gd": "LIVE_PET_NAMES_OK",
    "check_combat_result_recovery.gd": "COMBAT_RESULT_RECOVERY_OK",
    "check_combat_result_modes.gd": "COMBAT_RESULT_MODES_OK",
    "check_prepared_pet_preview.gd": "PREPARED_PET_PREVIEW_OK",
    "check_remote_image_retry.gd": "REMOTE_IMAGE_RETRY_OK",
    "check_remote_image_jit_subscription.gd": "REMOTE_IMAGE_JIT_SUBSCRIPTION_OK",
    "check_texture_button_hit.gd": "TEXTURE_BUTTON_HIT_OK",
}
RENDERER = {
    "check_display_preferences_persistence.gd": "DISPLAY_PREFERENCES_PERSISTENCE_OK",
    "check_memory_pressure.gd": "MEMORY_PRESSURE_OK",
    "check_battle_idle_warmup.gd": "BATTLE_IDLE_WARMUP_OK",
    "check_desktop_digest_history.gd": "DESKTOP_DIGEST_HISTORY_OK",
    "check_memory_challenge_layout.gd": "MEMORY_CHALLENGE_LAYOUT_OK",
    "check_versus_menu_art.gd": "VERSUS_MENU_ART_OK",
    "check_desktop_preparation_fidelity.gd": "DESKTOP_PREPARATION_FIDELITY_OK",
    "check_desktop_preparation.gd": "DESKTOP_PREPARATION_OK",
    "check_state_preparation_presets.gd": "STATE_PREPARATION_PRESETS_OK",
    "check_combat_pet_hp.gd": "COMBAT_PET_HP_OK",
    "check_mobile_quick_actions.gd": "MOBILE_QUICK_ACTIONS_OK",
    "check_mobile_state_preparation.gd": "MOBILE_STATE_PREPARATION_OK",
    "check_ui_launch.gd": "UI_LAUNCH_OK",
    "check_ui_launch_mobile.gd": "UI_LAUNCH_OK",
    "check_ui_launch_desktop.gd": "UI_LAUNCH_OK",
    "check_combat_multihit_bars.gd": "COMBAT_MULTIHIT_BARS_OK",
    "check_bag_effort_targets.gd": "BAG_EFFORT_TARGETS_OK",
    "check_bag_quantity_controls.gd": "BAG_QUANTITY_CONTROLS_OK",
    "check_combat_mobile_menu.gd": "COMBAT_CONTROLS_DURING_MEDIA_OK",
    "check_gaf_composition_pixels.gd": "GAF_COMPOSITION_PIXELS_OK",
    # Real GAF draw receipts are the boundary under test; the headless dummy
    # renderer cannot acknowledge these frames. Shared state tests run in Rust.
    "check_combat_buff_states.gd": "COMBAT_BUFF_STATES_OK",
    "check_combat_quiet_magic_death.gd": "COMBAT_QUIET_MAGIC_DEATH_OK",
    "check_combat_human_backdrop.gd": "COMBAT_HUMAN_BACKDROP_OK",
    "check_wing_idle_source_blends.gd": "WING_IDLE_SOURCE_BLENDS_OK",
    "check_android_qq_return.gd": "ANDROID_QQ_RETURN_OK",
    "check_bloodline_awakening.gd": "BLOODLINE_AWAKENING_OK",
    "check_combat_log_order.gd": "COMBAT_LOG_ORDER_OK",
    "check_expanded_log_history.gd": "EXPANDED_LOG_HISTORY_OK",
    "check_log_layout_lifecycle.gd": "LOG_LAYOUT_LIFECYCLE_OK",
    "check_ladder_rule_overlay.gd": "LADDER_RULE_OVERLAY_OK",
    "check_mixed_media_uploads.gd": "MIXED_MEDIA_UPLOADS_OK",
    "check_media_resource_ownership.gd": "MEDIA_RESOURCE_OWNERSHIP_OK",
    "check_ladder_history_actions.gd": "LADDER_HISTORY_ACTIONS_OK",
    "check_ladder_season_reward.gd": "LADDER_SEASON_REWARD_OK",
    "check_shell_series_gate.gd": "SHELL_SERIES_GATE_OK",
    "check_series_panels.gd": "SERIES_PANELS_OK",
    "check_fix_temper.gd": "FIX_TEMPER_OK",
    "check_combat_abyss_atlas.gd": "COMBAT_ABYSS_ATLAS_OK",
    "check_bag_training_completion.gd": "BAG_TRAINING_COMPLETION_OK",
    "check_yuxie_marks.gd": "YUXIE_MARKS_OK",
    "check_home_decorations_images.gd": "HOME_DECORATIONS_IMAGES_OK",
    "check_inspector_cell_pixels.gd": "INSPECTOR_CELL_PIXELS_OK",
    "check_inspector_cell_layout.gd": "INSPECTOR_CELL_LAYOUT_OK",
    "check_game_panels_preview.gd": "GAME_PANELS_PREVIEW_OK",
    "check_deferred_ui_pixel_sources.gd": "DEFERRED_UI_PIXELS_OK",
    "check_storage_outline_source.gd": "STORAGE_OUTLINE_SOURCE_OK",
    "check_startup_ui_resources.gd": "STARTUP_UI_RESOURCES_OK",
    "check_deferred_ui_images.gd": "DEFERRED_UI_IMAGES_OK",
    "check_image_admission_recovery.gd": "IMAGE_ADMISSION_RECOVERY_OK",
    "check_loading_art_handoff.gd": "LOADING_ART_HANDOFF_OK",
    "check_combat_switch_resource_reuse.gd": "COMBAT_SWITCH_RESOURCE_REUSE_OK",
    "check_combat_mark_composition.gd": "COMBAT_MARK_COMPOSITION_OK",
    "check_bag_paradise_cultivation.gd": "BAG_PARADISE_OK",
    "check_bag_intimacy_allocation.gd": "BAG_INTIMACY_ALLOCATION_OK",
    "check_combat_marks.gd": "COMBAT_MARKS_OK",
    "check_pandora_marks.gd": "PANDORA_MARKS_OK",
    "check_updater.gd": "UPDATER_OK",
    "check_startup_declaration.gd": "STARTUP_DECLARATION_OK",
    "check_auth_notification_ownership.gd": "AUTH_NOTIFICATION_OWNERSHIP_OK",
    "check_bag_attribute_bonuses.gd": "BAG_ATTRIBUTE_BONUSES_OK",
    "check_bag_training_admission.gd": "BAG_TRAINING_ADMISSION_OK",
    "check_bag_talent_refresh.gd": "BAG_TALENT_REFRESH_OK",
    "check_combat_deer_action_frames.gd": "COMBAT_DEER_ACTION_FRAMES_OK",
    "check_combat_snake_atlas.gd": "COMBAT_SNAKE_ATLAS_OK",
    "check_combat_snake_expressions.gd": "COMBAT_SNAKE_EXPRESSIONS_OK",
    "check_free_pvp_invitation.gd": "FREE_PVP_INVITATION_OK",
    "check_pet_page_invite_input.gd": "PET_PAGE_INVITE_INPUT_OK",
    "check_combat_magic_5005.gd": "COMBAT_MAGIC_5005_OK",
    "check_battle_animation_layout.gd": "BATTLE_ANIMATION_LAYOUT_OK",
    "check_combat_switch_outcomes.gd": "COMBAT_SWITCH_OUTCOMES_OK",
    "check_combat_switch_buffs.gd": "COMBAT_SWITCH_BUFFS_OK",
    "check_combat_form_outcomes.gd": "COMBAT_FORM_OUTCOMES_OK",
    "check_combat_form_media.gd": "COMBAT_FORM_MEDIA_OK",
    "check_combat_later_miss.gd": "COMBAT_LATER_MISS_OK",
    "check_combat_restored_switch_resource.gd": "COMBAT_RESTORED_SWITCH_RESOURCE_OK",
    "check_combat_cancellation_renderer.gd": "COMBAT_CANCELLATION_RENDERER_OK",
    "check_replay_hud_input.gd": "REPLAY_HUD_INPUT_OK",
    "check_replay_round_boundary.gd": "REPLAY_ROUND_BOUNDARY_OK",
    "check_combat_cast_handoff.gd": "COMBAT_CAST_HANDOFF_OK",
    "check_combat_pointer_owner.gd": "COMBAT_POINTER_OWNER_OK",
    "check_combat_skill_effect_visibility.gd": "COMBAT_SKILL_EFFECT_VISIBILITY_OK",
    "check_combat_recorded_skill_receipt_chain.gd": "COMBAT_RECORDED_SKILL_RECEIPT_CHAIN_OK",
    "check_combat_pet_scope_warm_replay.gd": "COMBAT_PET_SCOPE_WARM_REPLAY_OK",
    "check_combat_real_pet_previews.gd": "COMBAT_REAL_PET_PREVIEWS_OK",
    "check_combat_controls_during_media.gd": "COMBAT_CONTROLS_DURING_MEDIA_OK",
    "check_combat_controlled_round_boundary.gd": "COMBAT_CONTROLLED_ROUND_BOUNDARY_OK",
    "check_combat_result_authority.gd": "COMBAT_RESULT_AUTHORITY_OK",
    "check_combat_result_audio.gd": "COMBAT_RESULT_AUDIO_OK",
    "check_combat_result_media_lifecycle.gd": "COMBAT_RESULT_MEDIA_LIFECYCLE_OK",
    "check_combat_immunity_feedback.gd": "COMBAT_IMMUNITY_FEEDBACK_OK",
    "check_combat_capture_media.gd": "COMBAT_CAPTURE_MEDIA_OK",
    "check_gaf_operation_receipts.gd": "GAF_OPERATION_RECEIPTS_OK",
    "check_combat_operation_receipts.gd": "COMBAT_OPERATION_RECEIPTS_OK",
    "check_combat_live_escape.gd": "COMBAT_LIVE_ESCAPE_OK",
    "check_combat_escape_media.gd": "COMBAT_ESCAPE_MEDIA_OK",
    "check_combat_escape_playback.gd": "COMBAT_ESCAPE_PLAYBACK_OK",
    "check_combat_switch_handoff.gd": "COMBAT_SWITCH_HANDOFF_OK",
    "check_combat_hover_ownership.gd": "COMBAT_HOVER_OWNERSHIP_OK",
    "check_combat_action_error.gd": "COMBAT_ACTION_ERROR_OK",
    "check_combat_action_scope_waiting.gd": "COMBAT_ACTION_SCOPE_WAITING_OK",
    "check_combat_modal_surfaces.gd": "COMBAT_MODAL_SURFACES_OK",
    "check_combat_result_recovery.gd": "COMBAT_RESULT_RECOVERY_OK",
    "check_combat_input_ownership.gd": "COMBAT_INPUT_OWNERSHIP_OK",
    "check_combat_countdown.gd": "COMBAT_COUNTDOWN_OK",
    "check_combat_escape.gd": "COMBAT_ESCAPE_OK",
    "check_combat_item_pager.gd": "COMBAT_ITEM_PAGER_OK",
    "check_official_battle_sources.gd": "OFFICIAL_BATTLE_SOURCES_OK",
    "check_battle_loading.gd": "BATTLE_LOADING_OK",
    "check_combat_loading_intro_warm.gd": "COMBAT_LOADING_INTRO_WARM_OK",
    "check_combat_control_masks.gd": "COMBAT_CONTROL_MASKS_OK",
    "check_combat_capture_hints.gd": "COMBAT_CAPTURE_HINTS_OK",
    "check_combat_capture_rate_preview.gd": "COMBAT_CAPTURE_RATE_PREVIEW_OK",
    "check_combat_control_source.gd": "COMBAT_CONTROL_SOURCE_OK",
    "check_combat_content_hover.gd": "COMBAT_CONTENT_HOVER_OK",
    "check_combat_stage_interaction.gd": "COMBAT_STAGE_INTERACTION_OK",
    "check_combat_controls.gd": "COMBAT_CONTROLS_OK",
    "check_combat_source_numbers.gd": "COMBAT_SOURCE_NUMBERS_OK",
    "check_combat_number_warmup.gd": "COMBAT_NUMBER_WARMUP_OK",
    "check_gaf_shader_warmup.gd": "GAF_SHADER_WARMUP_OK",
    "check_combat_original_modes.gd": "COMBAT_ORIGINAL_MODES_OK",
    "check_combat_large_switches.gd": "COMBAT_LARGE_SWITCHES_OK",
    "check_combat_texture_quality.gd": "COMBAT_TEXTURE_QUALITY_OK",
    "check_bag_equipment_filters.gd": "BAG_EQUIPMENT_FILTERS_OK",
    "check_bag_inventory_hover.gd": "BAG_INVENTORY_HOVER_OK",
    "check_tool_notification.gd": "TOOL_NOTIFICATION_OK",
    "check_inspector_incremental.gd": "INSPECTOR_INCREMENTAL_OK",
    "check_inspector_switching.gd": "INSPECTOR_SWITCHING_OK",
    "check_inspector_bloodline_hover.gd": "INSPECTOR_BLOODLINE_HOVER_OK",
    "check_ui_refresh.gd": "UI_REFRESH_OK",
    "check_quick_action_feedback.gd": "QUICK_ACTION_FEEDBACK_OK",
    "check_inspector_shortcuts.gd": "INSPECTOR_SHORTCUTS_OK",
    "check_quick_roster_notifications.gd": "QUICK_ROSTER_NOTIFICATIONS_OK",
    "check_desktop_tools.gd": "DESKTOP_TOOLS_OK",
    "check_background_opacity.gd": "BACKGROUND_OPACITY_OK",
    "check_combat_music_preferences.gd": "COMBAT_MUSIC_PREFERENCES_OK",
    "check_background_sources.gd": "BACKGROUND_SOURCES_OK",
    "check_desktop_shell_settings.gd": "DESKTOP_SHELL_SETTINGS_OK",
    "check_replay_role_previews.gd": "REPLAY_ROLE_PREVIEWS_OK",
    "check_replay_details.gd": "REPLAY_DETAILS_OK",
    "check_replay_mirror.gd": "REPLAY_MIRROR_OK",
    "check_replay_skill_click.gd": "REPLAY_SKILL_CLICK_OK",
    "check_replay_controls_input.gd": "REPLAY_CONTROLS_INPUT_OK",
    "check_replay_return_handoff.gd": "REPLAY_RETURN_HANDOFF_OK",
    "check_host_signal_contract.gd": "HOST_SIGNAL_CONTRACT_OK",
    "check_replay_opening_preparation.gd": "REPLAY_OPENING_PREPARATION_OK",
    "check_replay_stage_native.gd": "REPLAY_STAGE_NATIVE_OK",
    "check_replay_real_recording_transport.gd": "REPLAY_REAL_RECORDING_H5_OK",
    "check_replay_private_old_recording.gd": "REPLAY_PRIVATE_OLD_RECORDING_OK",
    "check_replay_combat_audio_transport.gd": "REPLAY_COMBAT_AUDIO_OK",
    "check_combat_startup_native.gd": "COMBAT_STARTUP_NATIVE_OK",
    "check_combat_d9999_appear_end.gd": "COMBAT_D9999_APPEAR_END_OK",
    "check_combat_startup.gd": "COMBAT_STARTUP_OK",
    "check_combat_media_receipts.gd": "COMBAT_MEDIA_RECEIPTS_OK",
    "check_recordings.gd": "RECORDINGS_OK",
    "check_recording_transfers.gd": "RECORDING_TRANSFERS_OK",
    "check_diagnostic_layout.gd": "DIAGNOSTIC_LAYOUT_OK",
    "check_login_conflict.gd": "LOGIN_CONFLICT_OK",
    "check_session_disconnect.gd": "SESSION_DISCONNECT_OK",
    "check_session_navigation_confirmation.gd": "SESSION_NAVIGATION_CONFIRMATION_OK",
    "check_idle_protection_dialog.gd": "IDLE_PROTECTION_DIALOG_OK",
    "check_quick_actions.gd": "QUICK_ACTIONS_OK",
    "check_recovery_sync.gd": "RECOVERY_SYNC_OK",
    "check_gaf_failure_lifecycle.gd": "GAF_FAILURE_LIFECYCLE_OK",
    "check_gaf_compatibility.gd": "GAF_COMPATIBILITY_OK",
    "check_gaf_anomalous_resources.gd": "GAF_ANOMALOUS_RESOURCES_OK",
    "check_gaf_man_movie.gd": "GAF_MAN_MOVIE_OK",
    "check_gaf_recorded_death.gd": "GAF_RECORDED_DEATH_OK",
    "check_combat_media_recovery.gd": "COMBAT_MEDIA_RECOVERY_OK",
    "check_combat_opening_fallback.gd": "COMBAT_OPENING_FALLBACK_OK",
    "check_auth_dialog.gd": "AUTH_DIALOG_OK",
    "check_server_loading_render.gd": "SERVER_LOADING_RENDER_OK",
    "check_item_training_interaction.gd": "ITEM_TRAINING_INTERACTION_OK",
    "check_pvp_role_previews.gd": "PVP_ROLE_PREVIEWS_OK",
    "check_official_system_layout.gd": "OFFICIAL_SYSTEM_LAYOUT_OK",
    "check_official_gift_online_time.gd": "OFFICIAL_GIFT_ONLINE_TIME_OK",
    "check_combat_log.gd": "COMBAT_LOG_OK",
    "check_combat_log_layout.gd": "COMBAT_LOG_LAYOUT_OK",
    "check_desktop_combat_inspector.gd": "DESKTOP_COMBAT_INSPECTOR_OK",
    "check_combat_inspector_community.gd": "COMBAT_INSPECTOR_COMMUNITY_OK",
    "check_persistent_combat_settings.gd": "PERSISTENT_COMBAT_SETTINGS_OK",
    "check_desktop_workspace.gd": "DESKTOP_WORKSPACE_OK",
    "check_free_pvp_sync.gd": "FREE_PVP_SYNC_OK",
    "check_gaf_renderer.gd": "GAF_RENDERER_OK",
    "check_combat_diagnostics.gd": "COMBAT_DIAGNOSTICS_OK",
    "check_gaf_shader.gd": "GAF_SHADER_OK",
    "check_gaf_source_compositing.gd": "GAF_SOURCE_COMPOSITING_OK",
    "check_gaf_capture_repairs.gd": "GAF_CAPTURE_REPAIRS_OK",
    "check_combat_pet_portraits.gd": "COMBAT_PET_PORTRAITS_OK",
    "check_combat_layers.gd": "COMBAT_LAYERS_OK",
    "check_versus_backdrop_snapshot.gd": "VERSUS_BACKDROP_SNAPSHOT_OK",
    "check_combat_outside_pointer.gd": "COMBAT_OUTSIDE_POINTER_OK",
    "check_combat_long_session_soak.gd": "COMBAT_LONG_SESSION_SOAK_OK",
    "check_combat_weather.gd": "COMBAT_WEATHER_OK",
    "check_combat_source_lookahead.gd": "COMBAT_SOURCE_LOOKAHEAD_OK",
    "check_replay_zero_wait.gd": "REPLAY_ZERO_WAIT_OK",
    "check_skill_1509.gd": "SKILL_1509_OK",
    "check_combat_effect_lifecycle.gd": "COMBAT_EFFECT_LIFECYCLE_OK",
    "check_bag_ladder_layout.gd": "BAG_LADDER_LAYOUT_OK",
    "check_ladder_workflow.gd": "LADDER_WORKFLOW_OK",
    "check_ladder_prefab_alignment.gd": "LADDER_PREFAB_ALIGNMENT_OK",
    "check_pet_configuration.gd": "PET_CONFIGURATION_OK",
    "check_official_ui_fixes.gd": "OFFICIAL_UI_FIXES_OK",
    "check_storage_exchange_picker.gd": "STORAGE_EXCHANGE_PICKER_OK",
    "check_pet_previews.gd": "PET_PREVIEWS_OK",
}
# Native services can emit a terminal worker failure after the scene's OK
# marker. These lines go directly to the Rust logger/stderr, not push_error.
ERROR_LINE = re.compile(
    r"(?m)^(?:ERROR:|SCRIPT ERROR:|USER ERROR:)"
    r"|(?:license monitor|runtime log pump) did not stop before the drop deadline"
)


def wait_stopped_process_group(group, timeout=2):
    """Linux kill delivery is asynchronous even after the wrapper was reaped."""
    if not sys.platform.startswith("linux"):
        return
    deadline = time.monotonic() + timeout
    while True:
        running = False
        for entry in Path("/proc").iterdir():
            if not entry.name.isdigit():
                continue
            try:
                fields = (entry / "stat").read_text().rsplit(")", 1)[1].split()
            except (FileNotFoundError, ProcessLookupError, PermissionError):
                continue
            if int(fields[2]) == group and fields[0] not in {"Z", "X"}:
                running = True
                break
        if not running:
            return
        if time.monotonic() >= deadline:
            raise TimeoutError(f"Owned process group {group} did not stop after SIGKILL")
        time.sleep(0.01)


def stop_owned_process_group(process):
    """Stop and reap an engine/wrapper tree after timeout or interruption."""
    if os.name == "posix":
        try:
            os.killpg(process.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            process.communicate(timeout=2)
        except subprocess.TimeoutExpired:
            pass
        # The wrapper can exit while a display engine still owns the pipes.
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    else:
        subprocess.run(
            ["taskkill", "/PID", str(process.pid), "/T", "/F"],
            capture_output=True,
            check=False,
            timeout=5,
        )
    stdout, stderr = process.communicate(timeout=3)
    if os.name == "posix":
        wait_stopped_process_group(process.pid)
    return stdout, stderr


def _exit_on_termination_signal(signum, _frame):
    raise SystemExit(128 + signum)


def run_check(command, environment, timeout=180, cwd=REPO):
    """Own the engine and its display wrapper as one bounded process tree."""
    options = {"start_new_session": True} if os.name == "posix" else {
        "creationflags": subprocess.CREATE_NEW_PROCESS_GROUP
    }
    previous_term_handler = None
    term_handler_installed = False
    try:
        previous_term_handler = signal.signal(
            signal.SIGTERM, _exit_on_termination_signal
        )
        term_handler_installed = True
    except ValueError:
        # Python signal handlers are main-thread only. A worker-thread caller
        # still gets bounded cleanup for exceptions raised by its own caller.
        pass
    try:
        with subprocess.Popen(
            command,
            cwd=cwd,
            env=environment,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            **options,
        ) as process:
            try:
                stdout, stderr = process.communicate(timeout=timeout)
                return subprocess.CompletedProcess(
                    command, process.returncode, stdout, stderr
                )
            except subprocess.TimeoutExpired:
                stdout, stderr = stop_owned_process_group(process)
                raise subprocess.TimeoutExpired(
                    command, timeout, output=stdout, stderr=stderr
                )
            except BaseException:
                stop_owned_process_group(process)
                raise
    finally:
        if term_handler_installed:
            signal.signal(signal.SIGTERM, previous_term_handler)


def prepare_check_environment(filename, environment, temporary_root):
    """Seed registered auth/recording checks inside runner-owned data dirs."""
    case_environment = environment.copy()
    if filename not in SYNTHETIC_AUTH_CHECKS:
        return case_environment, None, None, None

    data_directory = Path(temporary_root) / f"{filename[:-3]}-data"
    data_directory.mkdir()
    seed_environment = environment.copy()
    seed_environment.pop(SYNTHETIC_AUTH_DATA_ENV, None)
    seed_command = [
        "cargo", "run", "-j", "4", "-p", "roco-auth",
        "--example", "seed_synthetic_auth_session", "--", str(data_directory),
    ]
    try:
        seed_result = run_check(
            seed_command,
            seed_environment,
            timeout=180,
            cwd=CARGO_WORKSPACE,
        )
    except subprocess.TimeoutExpired as error:
        case_environment[SYNTHETIC_AUTH_DATA_ENV] = str(data_directory)
        return case_environment, None, data_directory, error
    case_environment[SYNTHETIC_AUTH_DATA_ENV] = str(data_directory)
    return case_environment, seed_result, data_directory, None


def captured_text(value):
    if isinstance(value, bytes):
        return value.decode("utf-8", errors="replace")
    return value or ""


NATIVE = {"check_recording_native_dialogs.gd": "RECORDING_NATIVE_DIALOGS_OK"}


def has_unexpected_warning(filename: str, mode: str, log: str) -> bool:
    if filename in EXIT_LEAK_CHECKS:
        if re.search(r"(?mi)^(?:WARNING: .*ObjectDB.*leak|Leaked instance:)", log):
            return True
        if mode == "headless":
            return re.search(r"(?m)^WARNING:", log) is not None
    return filename in WARNING_FREE_CHECKS and re.search(r"(?m)^WARNING:", log) is not None


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in ("headless", "renderer", "native"):
        raise SystemExit("Usage: check_godot_scripts.py headless|renderer|native [check_name.gd ...]")
    godot = os.environ.get("GODOT_BIN")
    if not godot or not Path(godot).is_file():
        raise SystemExit("GODOT_BIN must point to the pinned Godot binary")
    registries = {"headless": HEADLESS, "renderer": RENDERER, "native": NATIVE}
    checks = dict(registries[sys.argv[1]])
    selected = sys.argv[2:]
    omitted = []
    if selected:
        unknown = set(selected) - checks.keys()
        if unknown:
            raise SystemExit(f"Unknown checks for {sys.argv[1]}: {sorted(unknown)}")
        checks = {name: checks[name] for name in selected}
    else:
        for name, required in EXTERNAL_INPUT_CHECKS.items():
            if name in checks and any(not os.environ.get(variable) for variable in required):
                checks.pop(name)
                omitted.append({"script": name, "requiredExternalInput": list(required)})
    if sys.argv[1] == "headless":
        for generator in ("generate_combat_dtos.py", "generate_mobile_quick_actions.py", "generate_desktop_preparation.py", "generate_weather_icons.py"):
            subprocess.run(
                [sys.executable, str(PROJECT / "Tools" / generator), "--check"],
                cwd=REPO, check=True, timeout=30,
            )
    results = []
    with tempfile.TemporaryDirectory(prefix="rocoedge-godot-check-") as temporary:
        environment = os.environ.copy()
        # `user://` must be per-run on every host. Godot reads the XDG variables on
        # Linux and APPDATA/LOCALAPPDATA on Windows; redirecting only the former
        # leaves Windows checks reading the developer's real profile, where a prior
        # run's journal is still inside the seven-day diagnostic window.
        for variable, subdirectory in (
            ("XDG_DATA_HOME", "data"),
            ("XDG_CONFIG_HOME", "config"),
            ("XDG_CACHE_HOME", "cache"),
            ("APPDATA", "appdata"),
            ("LOCALAPPDATA", "localappdata"),
        ):
            directory = Path(temporary) / subdirectory
            directory.mkdir()
            environment[variable] = str(directory)
        for filename, marker in checks.items():
            script = PROJECT / "Tests/Godot" / filename
            if not script.is_file():
                results.append({"script": filename, "passed": False, "reason": "missing script"})
                continue
            missing_inputs = [
                variable for variable in EXTERNAL_INPUT_CHECKS.get(filename, ())
                if not environment.get(variable)
            ]
            if missing_inputs:
                results.append({
                    "script": filename,
                    "passed": False,
                    "reason": "missing required external input",
                    "requiredExternalInput": missing_inputs,
                })
                continue
            case_environment, seed_result, data_directory, seed_timeout = prepare_check_environment(
                filename, environment, temporary
            )
            if seed_result is not None or seed_timeout is not None:
                stdout = captured_text(seed_timeout.output if seed_timeout is not None else seed_result.stdout)
                stderr = captured_text(seed_timeout.stderr if seed_timeout is not None else seed_result.stderr)
                seed_exit_code = None if seed_timeout is not None else seed_result.returncode
                seed_status = "timed out" if seed_timeout is not None else f"exit={seed_exit_code}"
                print(f"{filename}: synthetic auth seed {seed_status} data={data_directory}")
                if stdout:
                    print(f"{filename}: synthetic auth seed stdout:\n{stdout}", end="" if stdout.endswith("\n") else "\n")
                if stderr:
                    print(f"{filename}: synthetic auth seed stderr:\n{stderr}", file=sys.stderr, end="" if stderr.endswith("\n") else "\n")
                if seed_timeout is not None:
                    results.append({"script": filename, "passed": False, "seedTimeoutSeconds": 180, "seedDataDirectory": str(data_directory), "reason": "synthetic auth seed timed out"})
                    continue
                if seed_exit_code != 0:
                    results.append({"script": filename, "passed": False, "seedExitCode": seed_exit_code, "seedDataDirectory": str(data_directory), "reason": "synthetic auth seed failed"})
                    continue
            command = [godot, "--path", str(PROJECT), "--script", f"res://Tests/Godot/{filename}"]
            ui_pack = environment.get("ROCOEDGE_UI_RESOURCE_PCK", "")
            if ui_pack:
                if filename != "check_startup_ui_resources.gd" or not Path(ui_pack).is_absolute() or not Path(ui_pack).is_file():
                    results.append({"script": filename, "passed": False, "reason": "UI pack requires an existing absolute PCK and the startup UI check"})
                    continue
                # Boot from the real pack before any scripts enter the loader.
                # Mounting a full project's bytecode over already loaded source
                # scripts is not the exported application's engine contract.
                command = [godot, "--path", str(PROJECT), "--main-pack", ui_pack,
                           "--script", str(PROJECT / "Tests/Godot" / filename)]
            if sys.argv[1] == "headless":
                command.insert(1, "--headless")
            elif sys.argv[1] == "native":
                command = [sys.executable, str(PROJECT / "Tools/native_file_dialog_driver.py"), *command]
            elif shutil.which("xvfb-run"):
                # Force the virtual X display: inherited WAYLAND_DISPLAY otherwise
                # sends windows and pointer tests to the user's desktop instead.
                command = ["xvfb-run", "-a", "-s", "-screen 0 1920x1080x24", *command, "--display-driver", "x11"]
            elif not environment.get("DISPLAY") and not environment.get("WAYLAND_DISPLAY"):
                results.append({"script": filename, "passed": False, "reason": "xvfb-run or a display is required"})
                continue
            if filename in {"check_combat_multihit_bars.gd", "check_combat_mobile_menu.gd", "check_gaf_composition_pixels.gd", "check_combat_long_session_soak.gd", "check_combat_abyss_atlas.gd", "check_gaf_capture_repairs.gd", "check_gaf_source_compositing.gd", "check_combat_capture_media.gd", "check_combat_media_recovery.gd", "check_gaf_anomalous_resources.gd", "check_combat_opening_fallback.gd", "check_combat_deer_action_frames.gd", "check_combat_controlled_round_boundary.gd", "check_combat_cancellation_renderer.gd", "check_combat_controls_during_media.gd", "check_combat_large_switches.gd", "check_combat_switch_resource_reuse.gd", "check_combat_switch_buffs.gd", "check_combat_original_modes.gd", "check_combat_source_numbers.gd", "check_combat_later_miss.gd", "check_combat_skill_effect_visibility.gd", "check_combat_recorded_skill_receipt_chain.gd", "check_combat_cast_handoff.gd", "check_replay_round_boundary.gd", "check_replay_hud_input.gd", "check_replay_private_old_recording.gd", "check_recordings.gd"}:
                # Benchmark wall-clock latency at a declared draw cadence. An
                # occluded desktop window can otherwise be V-Sync throttled to
                # 1 Hz, making every real draw receipt take an extra second.
                command.extend(["--disable-vsync", "--max-fps", "60"])
            if filename in LAUNCH_ARGUMENTS:
                command.extend(["--", *LAUNCH_ARGUMENTS[filename]])
            try:
                # These checks present many complete authored movies; each cue
                # keeps its own settlement deadline. Bound the whole collection
                # separately so slow software rendering can finish every case.
                # The large-switch check runs 51 full switch/cast/reaction movies,
                # plus six openings, against the original native cache budget.
                timeout = {"check_gaf_renderer.gd": 360, "check_combat_effect_lifecycle.gd": 480, "check_combat_large_switches.gd": 480}.get(filename, 180)
                if filename == "check_combat_long_session_soak.gd":
                    # The selected real-time soak owns its wall-clock duration;
                    # reserve bounded preparation and shutdown time around it.
                    seconds = int(os.environ.get("ROCOEDGE_SOAK_SECONDS", "0"))
                    if not 5 <= seconds <= 3600:
                        raise SystemExit("ROCOEDGE_SOAK_SECONDS must be 5..3600")
                    timeout = seconds + 180
                if filename == "check_replay_private_old_recording.gd" and os.environ.get("ROCOEDGE_REPLAY_WHOLE_RECORD") == "1":
                    # The explicit whole-archive option plays all 35 source rounds;
                    # this bounds total wall time without changing per-cue deadlines.
                    timeout = 900
                completed = run_check(command, case_environment, timeout=timeout)
            except subprocess.TimeoutExpired as error:
                results.append({"script": filename, "passed": False, "reason": f"{timeout} second deadline exceeded"})
                print(f"{filename}: timeout\n{error.stdout or ''}\n{error.stderr or ''}", file=sys.stderr)
                continue
            log = completed.stdout + completed.stderr
            evidence_directory = os.environ.get(GODOT_EVIDENCE_DIR_ENV)
            if evidence_directory:
                evidence_path = Path(evidence_directory)
                evidence_path.mkdir(parents=True, exist_ok=True)
                (evidence_path / f"{filename}.log").write_text(log, encoding="utf-8")
            unexpected_warning = has_unexpected_warning(filename, sys.argv[1], log)
            passed = completed.returncode == 0 and marker in log and ERROR_LINE.search(log) is None and not unexpected_warning
            results.append({"script": filename, "passed": passed, "exitCode": completed.returncode, "successMarker": marker in log, "logError": ERROR_LINE.search(log) is not None, "unexpectedWarning": unexpected_warning})
            if not passed:
                print(f"{filename}:\n{log}", file=sys.stderr)
    summary = {"scope": f"godot_{sys.argv[1]}", "results": results}
    if omitted:
        summary["omitted"] = omitted
    print(json.dumps(summary, separators=(",", ":")))
    if any(not row["passed"] for row in results):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
