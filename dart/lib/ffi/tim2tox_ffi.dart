/// Tim2Tox FFI Bindings
///
/// This file provides Dart FFI bindings to the tim2tox C library.
/// It directly maps to the C functions defined in tim2tox_ffi.h.

import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart' as pkgffi;

// FFI function type definitions
typedef _init_c = ffi.Int32 Function();
typedef _init_with_path_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _set_file_recv_dir_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _set_log_file_c = ffi.Void Function(ffi.Pointer<pkgffi.Utf8>);
typedef _login_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
// R-08: Async login callback (success, error_code, error_message, user_data); error_message valid only during callback.
typedef _login_callback_native = ffi.Void Function(
    ffi.Int32 success,
    ffi.Int32 error_code,
    ffi.Pointer<pkgffi.Utf8> error_message,
    ffi.Pointer<ffi.Void> user_data);
typedef _login_async_c = ffi.Int32 Function(
    ffi.Int64 instance_id,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<ffi.NativeFunction<_login_callback_native>>,
    ffi.Pointer<ffi.Void>);
typedef _add_friend_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_text_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _poll_text_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _poll_custom_c = ffi.Int32 Function(ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _get_text_queue_drop_count_c = ffi.Int64 Function(ffi.Int32);
typedef _get_group_identity_snapshot_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _get_login_user_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _uninit_c = ffi.Void Function();
typedef _save_tox_profile_c = ffi.Void Function();
typedef _set_profile_passphrase_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _get_profile_passphrase_state_c = ffi.Int32 Function();
typedef _rekey_live_profile_passphrase_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>, ffi.Size, ffi.Int64);
typedef _get_friend_list_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _set_self_info_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _get_friend_apps_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _GetFriendApplicationsWithUnread = int Function(
    int, ffi.Pointer<ffi.Int8>, int, ffi.Pointer<ffi.Int32>);

typedef _get_friend_apps_for_instance_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _accept_friend_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _delete_friend_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _set_callback_c = ffi.Void Function(
    ffi.Pointer<ffi.NativeFunction<_event_cb_native>>, ffi.Pointer<ffi.Void>);
typedef _event_cb_native = ffi.Void Function(
    ffi.Int32, // event_type
    ffi.Pointer<pkgffi.Utf8>, // sender
    ffi.Pointer<ffi.Uint8>, // payload
    ffi.Int32, // payload_len
    ffi.Pointer<ffi.Void> // user
    );
typedef _set_typing_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>, ffi.Int32);
typedef _create_group_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _join_group_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_group_text_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_annotated_text_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
    ffi.Int32, ffi.Int32, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef SendAnnotatedText = int Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
    int, int, ffi.Pointer<ffi.Int8>, int);
typedef _get_pending_group_invites_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _reject_group_invite_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _debug_group_set_password_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _restore_group_invite_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Int64,
    ffi.Pointer<pkgffi.Utf8>);
typedef _dismiss_group_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>);
typedef _update_known_groups_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>);
typedef _get_known_groups_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _get_group_chat_id_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _set_group_chat_id_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _get_group_chat_id_from_storage_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _rejoin_known_groups_c = ffi.Int32 Function();
typedef _get_restored_conference_count_c = ffi.Int32 Function(ffi.Int64);
typedef _get_restored_conference_list_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Uint32>, ffi.Int32);
typedef _get_conference_peer_count_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32);
typedef _get_conference_peer_pubkeys_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _set_group_type_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _get_group_type_from_storage_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _set_auto_accept_group_invites_c = ffi.Int32 Function(
    ffi.Int64, ffi.Int32);
typedef _get_auto_accept_group_invites_c = ffi.Int32 Function(ffi.Int64);
typedef _set_retired_group_id_max_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint64);
typedef _set_group_info_field_c = ffi.Int32 Function(ffi.Int64,
    ffi.Pointer<pkgffi.Utf8>, ffi.Int32, ffi.Pointer<pkgffi.Utf8>);
typedef _can_set_group_topic_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>);
typedef _get_group_name_c = ffi.Int32 Function(ffi.Int64,
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _get_group_member_friend_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _send_group_receipt_c = ffi.Int32 Function(
    ffi.Int64,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>);
typedef _get_mm6_diag_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _mm6_send_crafted_challenge_c = ffi.Int32 Function(
    ffi.Int64,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>);
typedef _mm6_set_group_receipt_budgets_c = ffi.Int32 Function(
    ffi.Int64, ffi.Int32, ffi.Int32);
typedef _send_c2c_custom_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _send_c2c_control_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>,
  ffi.Pointer<ffi.Uint8>,
  ffi.Int32,
  ffi.Int32,
);
typedef _detach_default_instance_c = ffi.Int32 Function();
typedef _quarantine_default_instance_c = ffi.Int32 Function(ffi.Uint64);
typedef _default_epoch_c = ffi.Uint64 Function();
typedef _send_c2c_text_ex_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>,
  ffi.Pointer<pkgffi.Utf8>,
  ffi.Pointer<ffi.Int8>,
  ffi.Int32,
);
typedef _send_group_custom_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _send_file_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_file_tracked_c = ffi.Int64 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _send_avatar_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>,
  ffi.Pointer<ffi.Uint8>,
  ffi.Size,
);
typedef _delete_avatar_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>,
);
typedef _file_control_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Uint32, ffi.Int32);
typedef _get_self_connection_status_c = ffi.Int32 Function();
typedef _get_udp_port_c = ffi.Int32 Function(ffi.Int64);
typedef _get_dht_id_c = ffi.Int32 Function(ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _get_dht_id_for_instance_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32);
typedef _is_instance_initialized_c = ffi.Int32 Function(ffi.Int64);
typedef _is_instance_event_loop_running_c = ffi.Int32 Function(ffi.Int64);
typedef _get_session_epoch_c = ffi.Int64 Function(ffi.Int64);
typedef _add_bootstrap_node_c = ffi.Int32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>, ffi.Int32, ffi.Pointer<pkgffi.Utf8>);
// Test instance management functions
typedef _create_test_instance_c = ffi.Int64 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _create_test_instance_ex_c = ffi.Int64 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Int32, ffi.Int32);
typedef _create_bootstrap_instance_c = ffi.Int64 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Int32);
typedef _debug_sdk_listener_count_for_instance_c = ffi.Int32 Function(
    ffi.Int64);
typedef _set_current_instance_c = ffi.Int32 Function(ffi.Int64);
typedef _destroy_test_instance_c = ffi.Int32 Function(ffi.Int64);
typedef _get_current_instance_id_c = ffi.Int64 Function();
typedef _iterate_current_instance_c = ffi.Int32 Function(ffi.Int32);
typedef _iterate_all_instances_c = ffi.Int32 Function(ffi.Int32);
// DHT nodes API
typedef _dht_send_nodes_request_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>, ffi.Uint16, ffi.Pointer<pkgffi.Utf8>);
typedef _dht_nodes_response_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // public_key (hex string)
  ffi.Pointer<pkgffi.Utf8>, // ip
  ffi.Uint16, // port
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _set_dht_nodes_response_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_dht_nodes_response_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _irc_connect_channel_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Int32,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Int32,
    ffi.Pointer<pkgffi.Utf8>);
typedef _irc_disconnect_channel_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>);
typedef _irc_send_message_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _irc_is_connected_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _irc_load_library_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _irc_unload_library_c = ffi.Int32 Function();
typedef _irc_is_library_loaded_c = ffi.Int32 Function();

// IRC callback types
typedef _irc_connection_status_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // channel
  ffi.Int32, // status
  ffi.Pointer<pkgffi.Utf8>, // message
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _irc_user_list_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // channel
  ffi.Pointer<pkgffi.Utf8>, // users (comma-separated)
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _irc_user_join_part_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // channel
  ffi.Pointer<pkgffi.Utf8>, // nickname
  ffi.Int32, // joined (1 if joined, 0 if parted)
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _irc_set_connection_status_callback_c = ffi.Void Function(
  ffi.Pointer<ffi.NativeFunction<_irc_connection_status_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _irc_set_user_list_callback_c = ffi.Void Function(
  ffi.Pointer<ffi.NativeFunction<_irc_user_list_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _irc_set_user_join_part_callback_c = ffi.Void Function(
  ffi.Pointer<ffi.NativeFunction<_irc_user_join_part_callback_native>>,
  ffi.Pointer<ffi.Void>,
);

// Signaling callback types
typedef _signaling_invitation_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // inviter
  ffi.Pointer<pkgffi.Utf8>, // group_id
  ffi.Pointer<pkgffi.Utf8>, // data
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _signaling_cancel_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // inviter
  ffi.Pointer<pkgffi.Utf8>, // data
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _signaling_accept_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // invitee
  ffi.Pointer<pkgffi.Utf8>, // data
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _signaling_reject_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // invitee
  ffi.Pointer<pkgffi.Utf8>, // data
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _signaling_timeout_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // inviter
  ffi.Pointer<ffi.Void>, // user_data
);

typedef _signaling_add_listener_c = ffi.Int32 Function(
  ffi.Pointer<ffi.NativeFunction<_signaling_invitation_callback_native>>,
  ffi.Pointer<ffi.NativeFunction<_signaling_cancel_callback_native>>,
  ffi.Pointer<ffi.NativeFunction<_signaling_accept_callback_native>>,
  ffi.Pointer<ffi.NativeFunction<_signaling_reject_callback_native>>,
  ffi.Pointer<ffi.NativeFunction<_signaling_timeout_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _signaling_invite_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>, // invitee
  ffi.Pointer<pkgffi.Utf8>, // data
  ffi.Int32, // online_user_only
  ffi.Int32, // timeout
  ffi.Pointer<ffi.Int8>, // out_invite_id
  ffi.Int32, // out_invite_id_len
);
typedef _signaling_invite_in_group_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>, // group_id
  ffi.Pointer<pkgffi.Utf8>, // invitee_list
  ffi.Pointer<pkgffi.Utf8>, // data
  ffi.Int32, // online_user_only
  ffi.Int32, // timeout
  ffi.Pointer<ffi.Int8>, // out_invite_id
  ffi.Int32, // out_invite_id_len
);
typedef _signaling_cancel_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // data
);
typedef _signaling_accept_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // data
);
typedef _signaling_reject_c = ffi.Int32 Function(
  ffi.Pointer<pkgffi.Utf8>, // invite_id
  ffi.Pointer<pkgffi.Utf8>, // data
);
typedef _signaling_remove_listener_c = ffi.Void Function();

// Dart-compat per-instance signaling callback setter (C/Dart)
typedef _dart_set_signaling_cb_c = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _dart_set_signaling_cb_d = void Function(ffi.Pointer<ffi.Void>);

// Audio/Video (ToxAV) types (instance_id first; 0 = use current)
typedef _av_is_available_c = ffi.Int32 Function();
typedef _get_friend_connection_status_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32);
typedef _av_initialize_c = ffi.Int32 Function(ffi.Int64);
typedef _av_shutdown_c = ffi.Void Function(ffi.Int64);
typedef _av_iterate_c = ffi.Void Function(ffi.Int64);
typedef _av_start_call_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32, ffi.Uint32, ffi.Uint32);
typedef _av_answer_call_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32, ffi.Uint32, ffi.Uint32);
typedef _av_end_call_c = ffi.Int32 Function(ffi.Int64, ffi.Uint32);
typedef _av_mute_audio_c = ffi.Int32 Function(ffi.Int64, ffi.Uint32, ffi.Int32);
typedef _av_mute_video_c = ffi.Int32 Function(ffi.Int64, ffi.Uint32, ffi.Int32);
typedef _av_send_audio_frame_c = ffi.Int32 Function(ffi.Int64, ffi.Uint32,
    ffi.Pointer<ffi.Int16>, ffi.Size, ffi.Uint8, ffi.Uint32);
typedef _av_send_video_frame_c = ffi.Int32 Function(
    ffi.Int64,
    ffi.Uint32,
    ffi.Uint16,
    ffi.Uint16,
    ffi.Pointer<ffi.Uint8>,
    ffi.Pointer<ffi.Uint8>,
    ffi.Pointer<ffi.Uint8>,
    ffi.Int32,
    ffi.Int32,
    ffi.Int32);
typedef _av_set_audio_bit_rate_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32, ffi.Uint32);
typedef _av_set_video_bit_rate_c = ffi.Int32 Function(
    ffi.Int64, ffi.Uint32, ffi.Uint32);
typedef _av_call_callback_native = ffi.Void Function(
  ffi.Uint32, // friend_number
  ffi.Int32, // audio_enabled
  ffi.Int32, // video_enabled
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_call_state_callback_native = ffi.Void Function(
  ffi.Uint32, // friend_number
  ffi.Uint32, // state
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_audio_receive_callback_native = ffi.Void Function(
  ffi.Uint32, // friend_number
  ffi.Pointer<ffi.Int16>, // pcm
  ffi.Size, // sample_count
  ffi.Uint8, // channels
  ffi.Uint32, // sampling_rate
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_video_receive_callback_native = ffi.Void Function(
  ffi.Uint32, // friend_number
  ffi.Uint16, // width
  ffi.Uint16, // height
  ffi.Pointer<ffi.Uint8>, // y
  ffi.Pointer<ffi.Uint8>, // u
  ffi.Pointer<ffi.Uint8>, // v
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_set_call_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_call_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_set_call_state_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_call_state_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_set_audio_receive_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_audio_receive_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_set_video_receive_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_video_receive_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_audio_bitrate_callback_native = ffi.Void Function(
  ffi.Uint32, // friend_number
  ffi.Uint32, // audio_bit_rate
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_video_bitrate_callback_native = ffi.Void Function(
  ffi.Uint32, // friend_number
  ffi.Uint32, // video_bit_rate
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_set_audio_bitrate_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_audio_bitrate_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_set_video_bitrate_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_video_bitrate_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_conference_audio_receive_callback_native = ffi.Void Function(
  ffi.Pointer<pkgffi.Utf8>, // group_id
  ffi.Uint32, // conference_number
  ffi.Uint32, // peer_number
  ffi.Pointer<ffi.Int16>, // pcm
  ffi.Size, // sample_count
  ffi.Uint8, // channels
  ffi.Uint32, // sampling_rate
  ffi.Pointer<ffi.Void>, // user_data
);
typedef _av_conference_set_audio_receive_callback_c = ffi.Void Function(
  ffi.Int64,
  ffi.Pointer<ffi.NativeFunction<_av_conference_audio_receive_callback_native>>,
  ffi.Pointer<ffi.Void>,
);
typedef _av_conference_clear_pending_audio_c = ffi.Void Function(ffi.Int64);
typedef _av_conference_send_audio_frame_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>, // group_id
  ffi.Pointer<ffi.Int16>, // pcm
  ffi.Size, // sample_count
  ffi.Uint8, // channels
  ffi.Uint32, // sampling_rate
);
typedef _av_conference_enable_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>, // group_id
);
typedef _av_conference_disable_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>, // group_id
);
typedef _av_conference_is_enabled_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>, // group_id
);
typedef _av_conference_mute_c = ffi.Int32 Function(
  ffi.Int64,
  ffi.Pointer<pkgffi.Utf8>, // group_id
  ffi.Int32, // mute
);
typedef _get_friend_number_by_user_id_c = ffi.Uint32 Function(
    ffi.Pointer<pkgffi.Utf8>);
typedef _get_friend_number_by_user_id_for_instance_c = ffi.Uint32 Function(
    ffi.Int64, ffi.Pointer<pkgffi.Utf8>);
typedef _get_user_id_by_friend_number_c = ffi.Pointer<pkgffi.Utf8> Function(
    ffi.Uint32);

// Tox encryption/decryption function types
typedef _is_data_encrypted_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>, ffi.Size);
typedef _pass_encrypt_c = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // plaintext, plaintext_len
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // passphrase, passphrase_len
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // ciphertext, ciphertext_capacity
);
typedef _pass_decrypt_c = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // ciphertext, ciphertext_len
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // passphrase, passphrase_len
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // plaintext, plaintext_capacity
);
typedef _extract_tox_id_from_profile_c = ffi.Int32 Function(
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // profile_data, profile_len
  ffi.Pointer<ffi.Uint8>,
  ffi.Size, // passphrase, passphrase_len
  ffi.Pointer<ffi.Int8>,
  ffi.Size, // out_tox_id, out_tox_id_len
);
// Test-only: inject a raw JSON callback string into the Dart ReceivePort
typedef _inject_callback_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);

// ============================================================================
// Test-only: virtual clock + manual iteration FFI bindings.
// These map to tim2tox_ffi_set_test_mode / tim2tox_ffi_set_virtual_time_ms /
// tim2tox_ffi_iterate_instance. The C side suspends per-instance event_thread
// pumping when test mode is enabled, so the Dart harness can drive iteration
// against a shared virtual clock instead of wall time.
// ============================================================================
typedef _set_test_mode_c = ffi.Int32 Function(ffi.Int64, ffi.Int32);
typedef _set_virtual_time_ms_c = ffi.Int32 Function(ffi.Uint64);
typedef _iterate_instance_c = ffi.Int32 Function(ffi.Int64);
typedef _set_default_test_mode_c = ffi.Int32 Function(ffi.Int32);

/// Low-level FFI bindings to tim2tox C library
typedef _live_location_send_c = ffi.Int32 Function(
    ffi.Int64, ffi.Int64, ffi.Int32, ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _live_location_poll_c = ffi.Int32 Function(
    ffi.Int64, ffi.Int64, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _live_location_roster_c = ffi.Int32 Function(
    ffi.Int64, ffi.Int64, ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<ffi.Uint8>, ffi.Int32);

// Rendezvous groups (tim2tox_ffi.h "Rendezvous groups").
typedef _rendezvous_set_convention_c = ffi.Int32 Function(
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _rendezvous_join_c = ffi.Int32 Function(
    ffi.Pointer<ffi.Uint8>, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>);
typedef _rendezvous_leave_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _rendezvous_leave_all_c = ffi.Int32 Function();
typedef _rendezvous_send_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, ffi.Int32);
typedef _rendezvous_peer_count_c = ffi.Int32 Function(ffi.Pointer<pkgffi.Utf8>);
typedef _rendezvous_drop_count_c = ffi.Int32 Function();
typedef _dht_announce_capable_count_c = ffi.Int32 Function();

class Tim2ToxFfi {
  Tim2ToxFfi._(this._lib);

  /// Test-only base constructor for narrowly scoped binding fakes.
  ///
  /// Production code must use [open]. A fake must override every binding that
  /// its test invokes; this constructor does not provide a usable native API.
  Tim2ToxFfi.forTesting() : _lib = ffi.DynamicLibrary.process();

  final ffi.DynamicLibrary _lib;

  /// TEST SEAM: the underlying dynamic library, for lifecycle tests that
  /// must poke raw compat exports (e.g. registering a distinct per-instance
  /// listener to prove detach unwiring).
  ffi.DynamicLibrary get rawLibraryForTest => _lib;

  /// TEST SEAM: a null void pointer (avoids each test importing dart:ffi
  /// internals for it).
  static ffi.Pointer<ffi.Void> get nullPtr => ffi.nullptr;

  static String? _libraryPathOverride;
  static bool _libraryPathConfigured = false;
  static bool _libraryOpened = false;

  static void setLibraryPathOverride(String? path) {
    if (_libraryPathConfigured) {
      if (_libraryPathOverride != path) {
        throw StateError('Tim2Tox FFI library path is immutable.');
      }
      return;
    }
    if (_libraryOpened) {
      throw StateError('Tim2Tox FFI library is already open.');
    }
    if (path != null && !_isAbsoluteLibraryPath(path)) {
      throw ArgumentError('Tim2Tox FFI library path must be absolute.');
    }
    _libraryPathOverride = path;
    _libraryPathConfigured = true;
  }

  static bool _isAbsoluteLibraryPath(String path) => Platform.isWindows
      ? RegExp(r'^(?:[A-Za-z]:[\\/]|\\\\)').hasMatch(path)
      : path.startsWith('/');

  static String? fileControlErrorMessage(int result) => switch (result) {
        -1 => 'Invalid arguments.',
        -2 => 'Friend not found.',
        -3 => 'File transfer not found.',
        -4 => 'File control failed.',
        -5 => 'Local receive file could not be opened.',
        -6 => 'Avatar exceeds the 10 MiB receive limit.',
        -7 => 'Not enough storage to receive this file.',
        _ => null,
      };

  late final int Function() init =
      _lib.lookupFunction<_init_c, int Function()>('tim2tox_ffi_init');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) initWithPath =
      _lib.lookupFunction<_init_with_path_c,
          int Function(ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_init_with_path');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) setFileRecvDir =
      _lib.lookupFunction<
          _set_file_recv_dir_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_set_file_recv_dir');
  late final void Function(ffi.Pointer<pkgffi.Utf8>) setLogFileNative = _lib
      .lookupFunction<_set_log_file_c, void Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_set_log_file');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      login = _lib.lookupFunction<
          _login_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_login');
  late final int Function(
          int,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<ffi.NativeFunction<_login_callback_native>>,
          ffi.Pointer<ffi.Void>) loginAsync =
      _lib.lookupFunction<
          _login_async_c,
          int Function(
              int,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<ffi.NativeFunction<_login_callback_native>>,
              ffi.Pointer<ffi.Void>)>('tim2tox_ffi_login_async');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      addFriend = _lib.lookupFunction<
          _add_friend_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_add_friend');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      sendText = _lib.lookupFunction<
          _send_text_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_c2c_text');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      sendC2CAction = _lib.lookupFunction<
          _send_text_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_c2c_action');
  late final int Function(int, ffi.Pointer<ffi.Int8>, int) pollText =
      _lib.lookupFunction<
          _poll_text_c,
          int Function(
              int, ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_poll_text');

  /// Events the bounded native text queue behind [pollText] has dropped since
  /// process start. [eventClass]: 0 = typing / intermediate progress,
  /// 1 = chat messages, 2 = state events, -1 = all.
  late final int Function(int eventClass) getTextQueueDropCount =
      _lib.lookupFunction<_get_text_queue_drop_count_c, int Function(int)>(
          'tim2tox_ffi_get_text_queue_drop_count');

  /// Every group identity (chat id / conference id) and kind the native side
  /// currently knows for [instanceId], one `<group_id>\t<chat_id>\t<type>\n`
  /// line each (either value may be empty). Returns bytes written, 0 if none,
  /// or the negated required capacity when [buffer] is too small.
  late final int Function(int instanceId, ffi.Pointer<ffi.Int8> buffer,
          int bufferLen) getGroupIdentitySnapshotNative =
      _lib.lookupFunction<_get_group_identity_snapshot_c,
              int Function(int, ffi.Pointer<ffi.Int8>, int)>(
          'tim2tox_ffi_get_group_identity_snapshot');
  late final int Function(ffi.Pointer<ffi.Uint8>, int) pollCustom =
      _lib.lookupFunction<_poll_custom_c,
          int Function(ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_poll_custom');
  late final int Function(ffi.Pointer<ffi.Int8>, int) getLoginUser =
      _lib.lookupFunction<
          _get_login_user_c,
          int Function(
              ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_get_login_user');

  /// Returns the 76-hex-char Tox address (self public key + nospam + checksum)
  /// for the loaded profile, including before login or a DHT connection.
  /// Use this — not [getLoginUser] — when callers need the Tox identity.
  late final int Function(ffi.Pointer<ffi.Int8>, int) getSelfToxId =
      _lib.lookupFunction<
          _get_login_user_c,
          int Function(
              ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_get_self_tox_id');
  late final void Function() uninit =
      _lib.lookupFunction<_uninit_c, void Function()>('tim2tox_ffi_uninit');
  late final void Function() saveToxProfile =
      _lib.lookupFunction<_save_tox_profile_c, void Function()>(
          'tim2tox_ffi_save_tox_profile');

  /// Sets (or, with a null/empty buffer, clears) the passphrase used to encrypt
  /// the tox savedata every time it is persisted. See
  /// `tim2tox_ffi_set_profile_passphrase` in tim2tox_ffi.h for the contract.
  late final int Function(ffi.Pointer<ffi.Uint8>, int) setProfilePassphrase =
      _lib.lookupFunction<_set_profile_passphrase_c,
          int Function(ffi.Pointer<ffi.Uint8>,
              int)>('tim2tox_ffi_set_profile_passphrase');

  /// 1 when a savedata passphrase is set, 0 when not, -1 on error.
  late final int Function() getProfilePassphraseState =
      _lib.lookupFunction<_get_profile_passphrase_state_c,
          int Function()>('tim2tox_ffi_get_profile_passphrase_state');

  late final int Function(int, int) prepareProfileStorage =
      _lib.lookupFunction<ffi.Int32 Function(ffi.Int64, ffi.Int64), int Function(int, int)>(
          'tim2tox_ffi_prepare_profile_storage');

  late final int Function(int, int, int, int, ffi.Pointer<ffi.Uint8>, int,
      ffi.Pointer<ffi.Uint8>, int) cryptProfileStorage = _lib.lookupFunction<
          ffi.Int32 Function(ffi.Int64, ffi.Int64, ffi.Uint8, ffi.Int32,
              ffi.Pointer<ffi.Uint8>, ffi.Size, ffi.Pointer<ffi.Uint8>, ffi.Size),
          int Function(int, int, int, int, ffi.Pointer<ffi.Uint8>, int,
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_crypt_profile_storage');

  /// Applies the staged passphrase to the RUNNING session and persists it.
  /// See `tim2tox_ffi_rekey_live_profile_passphrase` for why this is separate
  /// from [setProfilePassphrase].
  late final int Function(ffi.Pointer<ffi.Uint8>, int, int)
      rekeyLiveProfilePassphrase = _lib.lookupFunction<
              _rekey_live_profile_passphrase_c,
              int Function(ffi.Pointer<ffi.Uint8>, int, int)>(
          'tim2tox_ffi_rekey_live_profile_passphrase');
  late final int Function(ffi.Pointer<ffi.Int8>, int) getFriendList =
      _lib.lookupFunction<
          _get_friend_list_c,
          int Function(
              ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_get_friend_list');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      setSelfInfo = _lib.lookupFunction<
          _set_self_info_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_set_self_info');
  late final int Function(ffi.Pointer<ffi.Int8>, int) getFriendApplications =
      _lib.lookupFunction<
          _get_friend_apps_c,
          int Function(ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_friend_applications');
  late final int Function(int, ffi.Pointer<ffi.Int8>, int)
      getFriendApplicationsForInstance = _lib.lookupFunction<
          _get_friend_apps_for_instance_c,
          int Function(int, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_friend_applications_for_instance');
  late final _GetFriendApplicationsWithUnread? _getFriendApplicationsWithUnread =
      _lookupFriendApplicationsWithUnread();

  _GetFriendApplicationsWithUnread? _lookupFriendApplicationsWithUnread() {
    try {
      return _lib.lookupFunction<
          ffi.Int32 Function(ffi.Int64, ffi.Pointer<ffi.Int8>, ffi.Int32,
              ffi.Pointer<ffi.Int32>),
          _GetFriendApplicationsWithUnread>(
        'tim2tox_ffi_get_friend_applications_with_unread_for_instance',
      );
    } on ArgumentError {
      return null;
    }
  }

  int getFriendApplicationsWithUnreadForInstance(
    int instanceId,
    ffi.Pointer<ffi.Int8> buffer,
    int capacity,
    ffi.Pointer<ffi.Int32> unreadCount,
  ) {
    final query = _getFriendApplicationsWithUnread;
    if (query != null) return query(instanceId, buffer, capacity, unreadCount);
    // Legacy libraries counted every visible application as unread.
    unreadCount.value = -1;
    return getFriendApplicationsForInstance(instanceId, buffer, capacity);
  }

  late final int Function(ffi.Pointer<pkgffi.Utf8>) acceptFriend = _lib
      .lookupFunction<_accept_friend_c, int Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_accept_friend');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) deleteFriend = _lib
      .lookupFunction<_delete_friend_c, int Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_delete_friend');
  late final void Function(ffi.Pointer<ffi.NativeFunction<_event_cb_native>>,
          ffi.Pointer<ffi.Void>) setCallback =
      _lib.lookupFunction<
          _set_callback_c,
          void Function(ffi.Pointer<ffi.NativeFunction<_event_cb_native>>,
              ffi.Pointer<ffi.Void>)>('tim2tox_ffi_set_callback');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, int) setTyping =
      _lib.lookupFunction<
          _set_typing_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>, int)>('tim2tox_ffi_set_typing');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<ffi.Int8>, int) createGroup =
      _lib.lookupFunction<
          _create_group_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_create_group');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      joinGroup = _lib.lookupFunction<
          _join_group_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_join_group');
  /// joinGroup for a password-protected group; same return values.
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      joinGroupWithPassword = _lib.lookupFunction<
          _join_group_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_join_group_with_password');
  /// Group invites awaiting the user's answer; see tim2tox_ffi.h for the line
  /// format. Negative return = required buffer size.
  late final int Function(ffi.Pointer<ffi.Int8>, int) getPendingGroupInvites =
      _lib.lookupFunction<
          _get_pending_group_invites_c,
          int Function(ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_pending_group_invites');
  late final int Function(
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          int,
          ffi.Pointer<pkgffi.Utf8>) restoreGroupInvite =
      _lib.lookupFunction<
          _restore_group_invite_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              int,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_restore_group_invite');
  /// 1 = a group send can reach someone, 0 = NGC group still syncing or
  /// without a confirmed peer, -1 = unknown group. See tim2tox_ffi.h.
  late final int Function(ffi.Pointer<pkgffi.Utf8>) groupWireReady = _lib
      .lookupFunction<_reject_group_invite_c, int Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_group_wire_ready');
  /// TEST SEAM (auto_tests only): toxcore group number of an NGC group id
  /// on the current instance, or -1.
  late final int Function(ffi.Pointer<pkgffi.Utf8>) debugGroupNumber = _lib
      .lookupFunction<_reject_group_invite_c, int Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_debug_group_number');
  /// TEST SEAM (auto_tests only): founder sets ("" clears) an NGC group's
  /// join password. 1 = set, 0 = toxcore refused, -1 = unknown group.
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      debugGroupSetPassword = _lib.lookupFunction<_debug_group_set_password_c,
              int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_debug_group_set_password');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) rejectGroupInvite =
      _lib.lookupFunction<_reject_group_invite_c,
          int Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_reject_group_invite');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      sendGroupText = _lib.lookupFunction<
          _send_group_text_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_group_text');
  late final SendAnnotatedText? sendAnnotatedText = () {
    try {
      return _lib.lookupFunction<_send_annotated_text_c, SendAnnotatedText>(
          'tim2tox_ffi_send_annotated_text');
    } on ArgumentError {
      return null;
    }
  }();
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      sendGroupAction = _lib.lookupFunction<
          _send_group_text_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_group_action');
  /// Cross-peer id (Tox_Group_Message_Id) of the group message most recently
  /// sent on THIS thread, or -1 when the last send produced none. Only
  /// meaningful immediately after a successful group send — see the C header.
  late final int Function() lastGroupSendMessageId = _lib.lookupFunction<
      ffi.Int64 Function(),
      int Function()>('tim2tox_ffi_last_group_send_message_id');

  /// Per-group public key the author is known by inside the group it just sent
  /// to (hex), or empty. NGC identities are per-group, so this — not the
  /// long-term Tox ID — is the sender component peers can agree on. The
  /// pointer is owned by native thread-local storage; copy it immediately.
  late final ffi.Pointer<pkgffi.Utf8> Function() lastGroupSendSelfKey =
      _lib.lookupFunction<
          ffi.Pointer<pkgffi.Utf8> Function(),
          ffi.Pointer<pkgffi.Utf8>
              Function()>('tim2tox_ffi_last_group_send_self_key');
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>) dismissGroupNative =
      _lib.lookupFunction<_dismiss_group_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
    'tim2tox_ffi_dismiss_group',
  );
  late final int Function(int, ffi.Pointer<ffi.Int8>, int) getKnownGroups =
      _lib.lookupFunction<
          _get_known_groups_c,
          int Function(
              int, ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_get_known_groups');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, int)
      sendC2CCustomNative = _lib.lookupFunction<
          _send_c2c_custom_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>,
              int)>('tim2tox_ffi_send_c2c_custom');
  late final int Function(
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<ffi.Uint8>,
    int,
    int,
  ) sendC2CControlNative = _lib.lookupFunction<
      _send_c2c_control_c,
      int Function(
        ffi.Pointer<pkgffi.Utf8>,
        ffi.Pointer<ffi.Uint8>,
        int,
        int,
      )>('tim2tox_ffi_send_c2c_control');
  late final int Function() detachDefaultInstance =
      _lib.lookupFunction<_detach_default_instance_c, int Function()>(
          'tim2tox_ffi_detach_default_instance');
  late final int Function(int) quarantineDefaultInstance =
      _lib.lookupFunction<_quarantine_default_instance_c, int Function(int)>(
          'tim2tox_ffi_quarantine_default_instance');
  late final int Function() debugSdkListenerCount =
      _lib.lookupFunction<_detach_default_instance_c, int Function()>(
          'tim2tox_ffi_debug_sdk_listener_count');
  late final int Function(int) debugSdkListenerCountForInstance =
      _lib.lookupFunction<_debug_sdk_listener_count_for_instance_c,
              int Function(int)>(
          'tim2tox_ffi_debug_sdk_listener_count_for_instance');
  late final int Function() defaultEpoch =
      _lib.lookupFunction<_default_epoch_c, int Function()>(
          'tim2tox_ffi_default_epoch');
  late final int Function() claimDefaultEpoch =
      _lib.lookupFunction<_default_epoch_c, int Function()>(
          'tim2tox_ffi_claim_default_epoch');
  late final int Function(
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<ffi.Int8>,
    int,
  ) sendTextEx = _lib.lookupFunction<
      _send_c2c_text_ex_c,
      int Function(
        ffi.Pointer<pkgffi.Utf8>,
        ffi.Pointer<pkgffi.Utf8>,
        ffi.Pointer<ffi.Int8>,
        int,
      )>('tim2tox_ffi_send_c2c_text_ex');
  late final int Function(
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<pkgffi.Utf8>,
    ffi.Pointer<ffi.Int8>,
    int,
  ) sendC2CActionEx = _lib.lookupFunction<
      _send_c2c_text_ex_c,
      int Function(
        ffi.Pointer<pkgffi.Utf8>,
        ffi.Pointer<pkgffi.Utf8>,
        ffi.Pointer<ffi.Int8>,
        int,
      )>('tim2tox_ffi_send_c2c_action_ex');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, int)
      sendGroupCustomNative = _lib.lookupFunction<
          _send_group_custom_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>,
              int)>('tim2tox_ffi_send_group_custom');
  /// Optional on older native artifacts. Probe before touching the bindings.
  late final bool hasLiveLocationTransport =
      _lib.providesSymbol('tim2tox_ffi_live_location_send') &&
      _lib.providesSymbol('tim2tox_ffi_live_location_poll') &&
      _lib.providesSymbol('tim2tox_ffi_live_location_roster') &&
      _lib.providesSymbol('tim2tox_ffi_live_location_chat_id') &&
      _lib.providesSymbol('tim2tox_ffi_get_session_epoch');

  late final int Function(int, int, int, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, int)
      liveLocationSend = _lib.lookupFunction<
          _live_location_send_c,
          int Function(int, int, int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>,
              int)>('tim2tox_ffi_live_location_send');

  late final int Function(int, int, ffi.Pointer<ffi.Uint8>, int)
      liveLocationPoll = _lib.lookupFunction<_live_location_poll_c,
          int Function(int, int, ffi.Pointer<ffi.Uint8>,
              int)>('tim2tox_ffi_live_location_poll');

  late final int Function(int, int, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<ffi.Uint8>, int)
      liveLocationRoster = _lib.lookupFunction<_live_location_roster_c,
          int Function(int, int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_live_location_roster');

  late final int Function(int, int, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<ffi.Uint8>, int)
      liveLocationChatId = _lib.lookupFunction<_live_location_roster_c,
          int Function(int, int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_live_location_chat_id');

  // --- Rendezvous groups (see RendezvousTransport) ---
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      rendezvousSetConvention = _lib.lookupFunction<
          _rendezvous_set_convention_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_rendezvous_set_convention');
  late final int Function(ffi.Pointer<ffi.Uint8>, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>) rendezvousJoin =
      _lib.lookupFunction<
          _rendezvous_join_c,
          int Function(ffi.Pointer<ffi.Uint8>, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_rendezvous_join');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) rendezvousLeave =
      _lib.lookupFunction<_rendezvous_leave_c,
          int Function(ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_rendezvous_leave');
  late final int Function() rendezvousLeaveAll = _lib.lookupFunction<
      _rendezvous_leave_all_c, int Function()>('tim2tox_ffi_rendezvous_leave_all');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<ffi.Uint8>, int) rendezvousSend =
      _lib.lookupFunction<
          _rendezvous_send_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_rendezvous_send');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) rendezvousPeerCount =
      _lib.lookupFunction<_rendezvous_peer_count_c,
          int Function(ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_rendezvous_peer_count');
  late final int Function() rendezvousDropCount = _lib.lookupFunction<
      _rendezvous_drop_count_c, int Function()>('tim2tox_ffi_rendezvous_drop_count');
  late final int Function() dhtAnnounceCapableCount = _lib.lookupFunction<
      _dht_announce_capable_count_c,
      int Function()>('tim2tox_ffi_dht_announce_capable_count');
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      sendFileNative = _lib.lookupFunction<
          _send_file_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_file');

  late final _sendFileTracked = _lookupTrackedSend();

  int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)?
      _lookupTrackedSend() {
    try {
      return _lib.lookupFunction<
          _send_file_tracked_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_file_tracked');
    } on ArgumentError {
      return null;
    }
  }

  ({int result, int? transferId}) sendFileTracked(
    int instanceId,
    ffi.Pointer<pkgffi.Utf8> userId,
    ffi.Pointer<pkgffi.Utf8> path,
  ) {
    final send = _sendFileTracked;
    if (send == null) {
      return (result: sendFileNative(instanceId, userId, path), transferId: null);
    }
    final transferId = send(instanceId, userId, path);
    return transferId > 0
        ? (result: 1, transferId: transferId)
        : (result: transferId, transferId: null);
  }

  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>, int)
      sendAvatarNative = _lib.lookupFunction<
          _send_avatar_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Uint8>,
              int)>('tim2tox_ffi_send_avatar');
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>) deleteAvatarNative =
      _lib.lookupFunction<_delete_avatar_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
    'tim2tox_ffi_delete_avatar',
  );
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>, int, int)
      fileControlNative = _lib.lookupFunction<
          _file_control_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, int,
              int)>('tim2tox_ffi_file_control');
  late final int Function() getSelfConnectionStatus =
      _lib.lookupFunction<_get_self_connection_status_c, int Function()>(
          'tim2tox_ffi_get_self_connection_status');
  late final int Function(int) getUdpPort =
      _lib.lookupFunction<_get_udp_port_c, int Function(int)>(
          'tim2tox_ffi_get_udp_port');
  late final int Function(ffi.Pointer<ffi.Int8>, int) getDhtIdNative = _lib
      .lookupFunction<_get_dht_id_c, int Function(ffi.Pointer<ffi.Int8>, int)>(
          'tim2tox_ffi_get_dht_id');
  late final int Function(int, ffi.Pointer<ffi.Int8>, int)
      getDhtIdForInstanceNative = _lib.lookupFunction<
          _get_dht_id_for_instance_c,
          int Function(int, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_dht_id_for_instance');
  late final int Function(int) isInstanceInitialized =
      _lib.lookupFunction<_is_instance_initialized_c, int Function(int)>(
          'tim2tox_ffi_is_instance_initialized');
  late final int Function(int) isInstanceEventLoopRunning =
      _lib.lookupFunction<_is_instance_event_loop_running_c, int Function(int)>(
          'tim2tox_ffi_is_instance_event_loop_running');

  /// Epoch of [instanceId]'s live native session, 0 when it has none. The
  /// native group notifications that carry no user_data are stamped with
  /// `instance_id` + `session_epoch`; one is current only while this returns
  /// its epoch (see tim2tox_ffi_get_session_epoch).
  late final int Function(int) getSessionEpoch =
      _lib.lookupFunction<_get_session_epoch_c, int Function(int)>(
          'tim2tox_ffi_get_session_epoch');
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, int, ffi.Pointer<pkgffi.Utf8>)
      addBootstrapNode = _lib.lookupFunction<
          _add_bootstrap_node_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, int,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_add_bootstrap_node');
  // DHT nodes API
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
          int, ffi.Pointer<pkgffi.Utf8>) dhtSendNodesRequestNative =
      _lib.lookupFunction<
          _dht_send_nodes_request_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>, int,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_dht_send_nodes_request');
  late final void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_dht_nodes_response_callback_native>>,
          ffi.Pointer<ffi.Void>) setDhtNodesResponseCallbackNative =
      _lib.lookupFunction<
              _set_dht_nodes_response_callback_c,
              void Function(
                  int,
                  ffi.Pointer<
                      ffi.NativeFunction<_dht_nodes_response_callback_native>>,
                  ffi.Pointer<ffi.Void>)>(
          'tim2tox_ffi_set_dht_nodes_response_callback');

  // Test instance management functions
  late final int Function(ffi.Pointer<pkgffi.Utf8>) createTestInstanceNative =
      _lib.lookupFunction<
          _create_test_instance_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_create_test_instance');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, int, int)
      createTestInstanceExNative = _lib.lookupFunction<
          _create_test_instance_ex_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, int,
              int)>('tim2tox_ffi_create_test_instance_ex');
  /// Headless DHT-only instance (LAN bootstrap node): no process-wide
  /// listeners, so its connection transitions never reach the session's
  /// `conn:` event queue. `udpStartPort` 0 keeps toxcore's default range.
  late final int Function(ffi.Pointer<pkgffi.Utf8>, int)
      createBootstrapInstanceNative = _lib.lookupFunction<
          _create_bootstrap_instance_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              int)>('tim2tox_ffi_create_bootstrap_instance');
  late final int Function(int) setCurrentInstance =
      _lib.lookupFunction<_set_current_instance_c, int Function(int)>(
          'tim2tox_ffi_set_current_instance');
  late final int Function(int) destroyTestInstance =
      _lib.lookupFunction<_destroy_test_instance_c, int Function(int)>(
          'tim2tox_ffi_destroy_test_instance');
  late final int Function() getCurrentInstanceId =
      _lib.lookupFunction<_get_current_instance_id_c, int Function()>(
          'tim2tox_ffi_get_current_instance_id');
  late final int Function(int) iterateCurrentInstance =
      _lib.lookupFunction<_iterate_current_instance_c, int Function(int)>(
          'tim2tox_ffi_iterate_current_instance');
  late final int Function(int) iterateAllInstances =
      _lib.lookupFunction<_iterate_all_instances_c, int Function(int)>(
          'tim2tox_ffi_iterate_all_instances');
  late final int Function(
          ffi.Pointer<pkgffi.Utf8>,
          int,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>,
          int,
          ffi.Pointer<pkgffi.Utf8>) ircConnectChannel =
      _lib.lookupFunction<
          _irc_connect_channel_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>,
              int,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              int,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_irc_connect_channel');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) ircDisconnectChannel =
      _lib.lookupFunction<
          _irc_disconnect_channel_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_irc_disconnect_channel');
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      ircSendMessage = _lib.lookupFunction<
          _irc_send_message_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_irc_send_message');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) ircIsConnected =
      _lib.lookupFunction<
          _irc_is_connected_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_irc_is_connected');
  late final int Function(ffi.Pointer<pkgffi.Utf8>) ircLoadLibrary =
      _lib.lookupFunction<
          _irc_load_library_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_irc_load_library');
  late final int Function() ircUnloadLibrary =
      _lib.lookupFunction<_irc_unload_library_c, int Function()>(
          'tim2tox_ffi_irc_unload_library');
  late final int Function() ircIsLibraryLoaded =
      _lib.lookupFunction<_irc_is_library_loaded_c, int Function()>(
          'tim2tox_ffi_irc_is_library_loaded');
  late final void Function(
      ffi.Pointer<ffi.NativeFunction<_irc_connection_status_callback_native>>,
      ffi
          .Pointer<ffi.Void>) ircSetConnectionStatusCallback = _lib
      .lookupFunction<
          _irc_set_connection_status_callback_c,
          void Function(
              ffi.Pointer<
                  ffi.NativeFunction<_irc_connection_status_callback_native>>,
              ffi.Pointer<
                  ffi.Void>)>('tim2tox_ffi_irc_set_connection_status_callback');
  late final void Function(
          ffi.Pointer<ffi.NativeFunction<_irc_user_list_callback_native>>,
          ffi.Pointer<ffi.Void>) ircSetUserListCallback =
      _lib.lookupFunction<
          _irc_set_user_list_callback_c,
          void Function(
              ffi.Pointer<ffi.NativeFunction<_irc_user_list_callback_native>>,
              ffi.Pointer<ffi.Void>)>('tim2tox_ffi_irc_set_user_list_callback');
  late final void Function(
      ffi.Pointer<ffi.NativeFunction<_irc_user_join_part_callback_native>>,
      ffi
          .Pointer<ffi.Void>) ircSetUserJoinPartCallback = _lib.lookupFunction<
      _irc_set_user_join_part_callback_c,
      void Function(
          ffi.Pointer<ffi.NativeFunction<_irc_user_join_part_callback_native>>,
          ffi.Pointer<
              ffi.Void>)>('tim2tox_ffi_irc_set_user_join_part_callback');

  // ============================================================================
  // Signaling (Call Invitation) FFI Bindings
  // ============================================================================

  late final int Function(
    ffi.Pointer<ffi.NativeFunction<_signaling_invitation_callback_native>>,
    ffi.Pointer<ffi.NativeFunction<_signaling_cancel_callback_native>>,
    ffi.Pointer<ffi.NativeFunction<_signaling_accept_callback_native>>,
    ffi.Pointer<ffi.NativeFunction<_signaling_reject_callback_native>>,
    ffi.Pointer<ffi.NativeFunction<_signaling_timeout_callback_native>>,
    ffi.Pointer<ffi.Void>,
  ) signalingAddListenerNative = _lib.lookupFunction<
      _signaling_add_listener_c,
      int Function(
        ffi.Pointer<ffi.NativeFunction<_signaling_invitation_callback_native>>,
        ffi.Pointer<ffi.NativeFunction<_signaling_cancel_callback_native>>,
        ffi.Pointer<ffi.NativeFunction<_signaling_accept_callback_native>>,
        ffi.Pointer<ffi.NativeFunction<_signaling_reject_callback_native>>,
        ffi.Pointer<ffi.NativeFunction<_signaling_timeout_callback_native>>,
        ffi.Pointer<ffi.Void>,
      )>('tim2tox_ffi_signaling_add_listener');

  late final void Function() signalingRemoveListener =
      _lib.lookupFunction<_signaling_remove_listener_c, void Function()>(
          'tim2tox_ffi_signaling_remove_listener');

  // Dart-compat per-instance signaling (sends via globalCallback with instance_id)
  late final void Function(ffi.Pointer<ffi.Void>)
      dartSetSignalingReceiveNewInvitationCallback =
      _lib.lookupFunction<_dart_set_signaling_cb_c, _dart_set_signaling_cb_d>(
          'DartSetSignalingReceiveNewInvitationCallback');
  late final void Function(ffi.Pointer<ffi.Void>)
      dartSetSignalingInvitationCancelledCallback =
      _lib.lookupFunction<_dart_set_signaling_cb_c, _dart_set_signaling_cb_d>(
          'DartSetSignalingInvitationCancelledCallback');
  late final void Function(ffi.Pointer<ffi.Void>)
      dartSetSignalingInviteeAcceptedCallback =
      _lib.lookupFunction<_dart_set_signaling_cb_c, _dart_set_signaling_cb_d>(
          'DartSetSignalingInviteeAcceptedCallback');
  late final void Function(ffi.Pointer<ffi.Void>)
      dartSetSignalingInviteeRejectedCallback =
      _lib.lookupFunction<_dart_set_signaling_cb_c, _dart_set_signaling_cb_d>(
          'DartSetSignalingInviteeRejectedCallback');
  late final void Function(ffi.Pointer<ffi.Void>)
      dartSetSignalingInvitationTimeoutCallback =
      _lib.lookupFunction<_dart_set_signaling_cb_c, _dart_set_signaling_cb_d>(
          'DartSetSignalingInvitationTimeoutCallback');
  late final void Function(ffi.Pointer<ffi.Void>)
      dartSetSignalingInvitationModifiedCallback =
      _lib.lookupFunction<_dart_set_signaling_cb_c, _dart_set_signaling_cb_d>(
          'DartSetSignalingInvitationModifiedCallback');
  late final void Function() dartRemoveSignalingListenerForCurrentInstance =
      _lib.lookupFunction<ffi.Void Function(), void Function()>(
          'DartRemoveSignalingListenerForCurrentInstance');

  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
          int, int, ffi.Pointer<ffi.Int8>, int) signalingInviteNative =
      _lib.lookupFunction<
          _signaling_invite_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>, int,
              int, ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_signaling_invite');

  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>, int, int, ffi.Pointer<ffi.Int8>, int)
      signalingInviteInGroupNative = _lib.lookupFunction<
          _signaling_invite_in_group_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              int,
              int,
              ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_signaling_invite_in_group');

  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      signalingCancelNative = _lib.lookupFunction<
          _signaling_cancel_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_signaling_cancel');

  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      signalingAcceptNative = _lib.lookupFunction<
          _signaling_accept_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_signaling_accept');

  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      signalingRejectNative = _lib.lookupFunction<
          _signaling_reject_c,
          int Function(ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_signaling_reject');

  // ============================================================================
  // Audio/Video (ToxAV) FFI Bindings
  // ============================================================================

  late final int Function() avIsAvailableNative =
      _lib.lookupFunction<_av_is_available_c, int Function()>(
          'tim2tox_ffi_av_is_available');

  /// Whether the loaded native library was compiled with a real ToxAV backend
  /// (BUILD_TOXAV). Returns false both for stub builds and for older
  /// libraries that predate the probe symbol — either way calling is not
  /// trustworthy, so callers get an honest "unavailable".
  bool get avIsAvailable {
    try {
      return avIsAvailableNative() == 1;
    } on ArgumentError {
      // Symbol missing: library predates tim2tox_ffi_av_is_available.
      return false;
    }
  }

  late final int Function(int) avInitialize =
      _lib.lookupFunction<_av_initialize_c, int Function(int)>(
          'tim2tox_ffi_av_initialize');
  late final void Function(int) avShutdown =
      _lib.lookupFunction<_av_shutdown_c, void Function(int)>(
          'tim2tox_ffi_av_shutdown');
  late final void Function(int) avIterate =
      _lib.lookupFunction<_av_iterate_c, void Function(int)>(
          'tim2tox_ffi_av_iterate');
  late final int Function(int, int, int, int) avStartCallNative =
      _lib.lookupFunction<_av_start_call_c, int Function(int, int, int, int)>(
          'tim2tox_ffi_av_start_call');
  late final int Function(int, int, int, int) avAnswerCallNative =
      _lib.lookupFunction<_av_answer_call_c, int Function(int, int, int, int)>(
          'tim2tox_ffi_av_answer_call');
  late final int Function(int, int) avEndCallNative =
      _lib.lookupFunction<_av_end_call_c, int Function(int, int)>(
          'tim2tox_ffi_av_end_call');
  late final int Function(int, int, int) avMuteAudioNative =
      _lib.lookupFunction<_av_mute_audio_c, int Function(int, int, int)>(
          'tim2tox_ffi_av_mute_audio');
  late final int Function(int, int, int) avMuteVideoNative =
      _lib.lookupFunction<_av_mute_video_c, int Function(int, int, int)>(
          'tim2tox_ffi_av_mute_video');
  late final int Function(int, int, ffi.Pointer<ffi.Int16>, int, int, int)
      avSendAudioFrameNative = _lib.lookupFunction<
          _av_send_audio_frame_c,
          int Function(int, int, ffi.Pointer<ffi.Int16>, int, int,
              int)>('tim2tox_ffi_av_send_audio_frame');
  late final int Function(int, int, int, int, ffi.Pointer<ffi.Uint8>,
          ffi.Pointer<ffi.Uint8>, ffi.Pointer<ffi.Uint8>, int, int, int)
      avSendVideoFrameNative = _lib.lookupFunction<
          _av_send_video_frame_c,
          int Function(
              int,
              int,
              int,
              int,
              ffi.Pointer<ffi.Uint8>,
              ffi.Pointer<ffi.Uint8>,
              ffi.Pointer<ffi.Uint8>,
              int,
              int,
              int)>('tim2tox_ffi_av_send_video_frame');
  late final int Function(int, int, int) avSetAudioBitRateNative = _lib
      .lookupFunction<_av_set_audio_bit_rate_c, int Function(int, int, int)>(
          'tim2tox_ffi_av_set_audio_bit_rate');
  late final int Function(int, int, int) avSetVideoBitRateNative = _lib
      .lookupFunction<_av_set_video_bit_rate_c, int Function(int, int, int)>(
          'tim2tox_ffi_av_set_video_bit_rate');
  late final void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_av_call_callback_native>>,
          ffi.Pointer<ffi.Void>) avSetCallCallbackNative =
      _lib.lookupFunction<
          _av_set_call_callback_c,
          void Function(
              int,
              ffi.Pointer<ffi.NativeFunction<_av_call_callback_native>>,
              ffi.Pointer<ffi.Void>)>('tim2tox_ffi_av_set_call_callback');
  late final void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_av_call_state_callback_native>>,
          ffi.Pointer<ffi.Void>) avSetCallStateCallbackNative =
      _lib.lookupFunction<
          _av_set_call_state_callback_c,
          void Function(
              int,
              ffi.Pointer<ffi.NativeFunction<_av_call_state_callback_native>>,
              ffi.Pointer<ffi.Void>)>('tim2tox_ffi_av_set_call_state_callback');
  late final void Function(
      int,
      ffi.Pointer<ffi.NativeFunction<_av_audio_receive_callback_native>>,
      ffi.Pointer<
          ffi.Void>) avSetAudioReceiveCallbackNative = _lib.lookupFunction<
      _av_set_audio_receive_callback_c,
      void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_av_audio_receive_callback_native>>,
          ffi.Pointer<ffi.Void>)>('tim2tox_ffi_av_set_audio_receive_callback');
  late final void Function(
      int,
      ffi.Pointer<ffi.NativeFunction<_av_video_receive_callback_native>>,
      ffi.Pointer<
          ffi.Void>) avSetVideoReceiveCallbackNative = _lib.lookupFunction<
      _av_set_video_receive_callback_c,
      void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_av_video_receive_callback_native>>,
          ffi.Pointer<ffi.Void>)>('tim2tox_ffi_av_set_video_receive_callback');
  late final void Function(
      int,
      ffi.Pointer<ffi.NativeFunction<_av_audio_bitrate_callback_native>>,
      ffi.Pointer<
          ffi.Void>) avSetAudioBitrateCallbackNative = _lib.lookupFunction<
      _av_set_audio_bitrate_callback_c,
      void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_av_audio_bitrate_callback_native>>,
          ffi.Pointer<ffi.Void>)>('tim2tox_ffi_av_set_audio_bitrate_callback');
  late final void Function(
      int,
      ffi.Pointer<ffi.NativeFunction<_av_video_bitrate_callback_native>>,
      ffi.Pointer<
          ffi.Void>) avSetVideoBitrateCallbackNative = _lib.lookupFunction<
      _av_set_video_bitrate_callback_c,
      void Function(
          int,
          ffi.Pointer<ffi.NativeFunction<_av_video_bitrate_callback_native>>,
          ffi.Pointer<ffi.Void>)>('tim2tox_ffi_av_set_video_bitrate_callback');
  late final void Function(
          int,
          ffi.Pointer<
              ffi.NativeFunction<_av_conference_audio_receive_callback_native>>,
          ffi.Pointer<ffi.Void>) avConferenceSetAudioReceiveCallbackNative =
      _lib.lookupFunction<
              _av_conference_set_audio_receive_callback_c,
              void Function(
                  int,
                  ffi.Pointer<
                      ffi.NativeFunction<
                          _av_conference_audio_receive_callback_native>>,
                  ffi.Pointer<ffi.Void>)>(
          'tim2tox_ffi_av_conference_set_audio_receive_callback');
  late final void Function(int) avConferenceClearPendingAudioNative = _lib
      .lookupFunction<_av_conference_clear_pending_audio_c, void Function(int)>(
          'tim2tox_ffi_av_conference_clear_pending_audio');
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int16>, int, int, int)
      avConferenceSendAudioFrameNative = _lib.lookupFunction<
          _av_conference_send_audio_frame_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int16>,
              int, int, int)>('tim2tox_ffi_av_conference_send_audio_frame');
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>)
      avConferenceEnableNative = _lib.lookupFunction<_av_conference_enable_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
    'tim2tox_ffi_av_conference_enable',
  );
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>)
      avConferenceDisableNative = _lib.lookupFunction<_av_conference_disable_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
    'tim2tox_ffi_av_conference_disable',
  );
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>)
      avConferenceIsEnabledNative = _lib.lookupFunction<
          _av_conference_is_enabled_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
    'tim2tox_ffi_av_conference_is_enabled',
  );
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>, int)
      avConferenceMuteNative = _lib.lookupFunction<_av_conference_mute_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, int)>(
    'tim2tox_ffi_av_conference_mute',
  );
  late final int Function(ffi.Pointer<pkgffi.Utf8>)
      getFriendNumberByUserIdNative = _lib.lookupFunction<
              _get_friend_number_by_user_id_c,
              int Function(ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_get_friend_number_by_user_id');
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>)
      getFriendNumberByUserIdForInstanceNative = _lib.lookupFunction<
              _get_friend_number_by_user_id_for_instance_c,
              int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_get_friend_number_by_user_id_for_instance');
  late final ffi.Pointer<pkgffi.Utf8> Function(int)
      getUserIdByFriendNumberNative = _lib.lookupFunction<
          _get_user_id_by_friend_number_c,
          ffi.Pointer<pkgffi.Utf8> Function(
              int)>('tim2tox_ffi_get_user_id_by_friend_number');

  /// Friend transport connection status: 0 = offline, 1 = TCP, 2 = UDP,
  /// -1 = error. Cheap, thread-safe; used by call reconnect watchdogs.
  late final int Function(int, int) getFriendConnectionStatusNative = _lib
      .lookupFunction<_get_friend_connection_status_c, int Function(int, int)>(
          'tim2tox_ffi_get_friend_connection_status');

  // Update known groups list in C++ layer (called when knownGroups changes in Dart)
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>)
      updateKnownGroupsNative = _lib.lookupFunction<
          _update_known_groups_c,
          int Function(int,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_update_known_groups');

  // Get known groups from C++ layer
  late final int Function(int, ffi.Pointer<ffi.Int8>, int)
      getKnownGroupsNative = _lib.lookupFunction<
          _get_known_groups_c,
          int Function(
              int, ffi.Pointer<ffi.Int8>, int)>('tim2tox_ffi_get_known_groups');

  // Get full tox group chat_id from groupID
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, int)
      getGroupChatIdNative = _lib.lookupFunction<
          _get_group_chat_id_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_group_chat_id');

  // Store/Get group chat_id from persistence
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      setGroupChatIdNative = _lib.lookupFunction<
          _set_group_chat_id_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_set_group_chat_id');

  // Get count of conferences restored from savedata (for discovering and assigning group_ids)
  late final int Function(int) getRestoredConferenceCountNative =
      _lib.lookupFunction<_get_restored_conference_count_c, int Function(int)>(
          'tim2tox_ffi_get_restored_conference_count');

  // Get list of conference numbers restored from savedata
  late final int Function(int, ffi.Pointer<ffi.Uint32>, int)
      getRestoredConferenceListNative = _lib.lookupFunction<
          _get_restored_conference_list_c,
          int Function(int, ffi.Pointer<ffi.Uint32>,
              int)>('tim2tox_ffi_get_restored_conference_list');

  // Get peer count for a specific conference
  late final int Function(int, int) getConferencePeerCountNative =
      _lib.lookupFunction<_get_conference_peer_count_c, int Function(int, int)>(
          'tim2tox_ffi_get_conference_peer_count');

  // Get comma-separated hex pubkeys of all peers in a conference
  late final int Function(int, int, ffi.Pointer<ffi.Int8>, int)
      getConferencePeerPubkeysNative = _lib.lookupFunction<
          _get_conference_peer_pubkeys_c,
          int Function(int, int, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_conference_peer_pubkeys');

  // Set group type in C++ storage (e.g. "conference") so RejoinKnownGroups can match
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      setGroupTypeNative = _lib.lookupFunction<
          _set_group_type_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_set_group_type');

  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, int)
      getGroupTypeFromStorageNative = _lib.lookupFunction<
          _get_group_type_from_storage_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_group_type_from_storage');

  // Rejoin all known groups using stored chat_id (c-toxcore recommended approach)
  late final int Function() rejoinKnownGroupsNative =
      _lib.lookupFunction<_rejoin_known_groups_c, int Function()>(
          'tim2tox_ffi_rejoin_known_groups');

  // Auto-accept group invites setting
  late final int Function(int, int) setAutoAcceptGroupInvitesNative = _lib
      .lookupFunction<_set_auto_accept_group_invites_c, int Function(int, int)>(
          'tim2tox_ffi_set_auto_accept_group_invites');
  late final int Function(int) getAutoAcceptGroupInvitesNative =
      _lib.lookupFunction<_get_auto_accept_group_invites_c, int Function(int)>(
          'tim2tox_ffi_get_auto_accept_group_invites');

  /// Highest `tox_<n>` suffix the account ever used (see
  /// `tim2tox_ffi_set_retired_group_id_max`).
  late final int Function(int, int) setRetiredGroupIdMaxNative = _lib
      .lookupFunction<_set_retired_group_id_max_c, int Function(int, int)>(
          'tim2tox_ffi_set_retired_group_id_max');

  /// Publish a group edit: field 1 = name, 3 = notification. Returns 1 ok,
  /// -2 not permitted (topic lock), 0 failure.
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, int, ffi.Pointer<pkgffi.Utf8>)
      setGroupInfoFieldNative = _lib.lookupFunction<
          _set_group_info_field_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, int,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_set_group_info_field');

  /// May we set this NGC group's topic (announcement) now: 1 yes, 0 no
  /// (topic lock / observer), -1 unknown (conference, unmapped group).
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>) canSetGroupTopicNative =
      _lib.lookupFunction<_can_set_group_topic_c,
              int Function(int, ffi.Pointer<pkgffi.Utf8>)>(
          'tim2tox_ffi_can_set_group_topic');

  /// Friend (long-term key) behind an NGC per-group member key; bytes
  /// written, 0 when unknown.
  late final int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, int)
      getGroupMemberFriendNative = _lib.lookupFunction<
          _get_group_member_friend_c,
          int Function(ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_group_member_friend');

  /// Private group receipt to the author: 1 sent, -2 unsupported (legacy
  /// conference), 0 failure.
  late final int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
          ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>)
      sendGroupReceiptNative = _lib.lookupFunction<
          _send_group_receipt_c,
          int Function(
              int,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>,
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_send_group_receipt');

  /// MM-6 identity-proof counters plus the last proof payload received, as a
  /// JSON object written into the caller's buffer. Returns bytes written.
  late final int Function(int, ffi.Pointer<ffi.Int8>, int) getMm6DiagNative =
      _lib.lookupFunction<_get_mm6_diag_c,
          int Function(int, ffi.Pointer<ffi.Int8>, int)>(
      'tim2tox_ffi_get_mm6_diag');

  int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
      ffi.Pointer<pkgffi.Utf8>)? _mm6SendCraftedChallengeNative;
  bool _mm6SendCraftedChallengeLookedUp = false;

  /// MM-6 harness hook: challenge a friend while naming someone else's
  /// per-group key. 1 sent, 0 failure.
  ///
  /// **Null when the loaded library does not export it**, which is the normal
  /// case: the C symbol is compiled in only with
  /// `-DTIM2TOX_ENABLE_TEST_HOOKS=ON` (`build_ffi.sh`, i.e. the auto_tests
  /// build). Callers must treat null as "not available in this build" — skip
  /// the test — rather than assume the hook exists.
  int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<pkgffi.Utf8>,
      ffi.Pointer<pkgffi.Utf8>)? get mm6SendCraftedChallengeNative {
    if (!_mm6SendCraftedChallengeLookedUp) {
      _mm6SendCraftedChallengeLookedUp = true;
      try {
        _mm6SendCraftedChallengeNative = _lib.lookupFunction<
            _mm6_send_crafted_challenge_c,
            int Function(
                int,
                ffi.Pointer<pkgffi.Utf8>,
                ffi.Pointer<pkgffi.Utf8>,
                ffi.Pointer<pkgffi.Utf8>)>(
            'tim2tox_ffi_mm6_send_crafted_challenge');
      } catch (_) {
        // dart:ffi throws ArgumentError when the symbol is absent.
        _mm6SendCraftedChallengeNative = null;
      }
    }
    return _mm6SendCraftedChallengeNative;
  }

  int Function(int, int, int)? _mm6SetGroupReceiptBudgetsNative;
  bool _mm6SetGroupReceiptBudgetsLookedUp = false;

  /// TEST-ONLY seam: set this instance's INBOUND group-receipt budgets
  /// (`perSenderLimit`, `globalLimit`); either value `<= 0` restores that
  /// budget's compiled-in default. Returns 1 applied, 0 no such instance.
  ///
  /// The native caps are sized for honest traffic (2048 per sender per minute,
  /// 16384 shared), so the refusal path cannot be driven by out-sending them:
  /// 2048+ sends do not fit in the 60s window they must land inside. Lowering
  /// the cap first is the only honest way to test it. The caps are read where
  /// the budget is charged, so set them BEFORE the traffic, and read
  /// `groupReceipts.perSenderLimit` / `.globalLimit` back from
  /// [getMm6DiagNative] to confirm. Windows are not reset: a cap below what the
  /// current window already spent refuses the very next receipt.
  ///
  /// **Null when the loaded library does not export it** — the same
  /// `-DTIM2TOX_ENABLE_TEST_HOOKS=ON` gate as
  /// [mm6SendCraftedChallengeNative]; app and packaging builds must not carry
  /// it. Callers treat null as "not available in this build".
  int Function(int, int, int)? get mm6SetGroupReceiptBudgetsNative {
    if (!_mm6SetGroupReceiptBudgetsLookedUp) {
      _mm6SetGroupReceiptBudgetsLookedUp = true;
      try {
        _mm6SetGroupReceiptBudgetsNative = _lib.lookupFunction<
            _mm6_set_group_receipt_budgets_c, int Function(int, int, int)>(
            'tim2tox_ffi_mm6_set_group_receipt_budgets');
      } catch (_) {
        // dart:ffi throws ArgumentError when the symbol is absent.
        _mm6SetGroupReceiptBudgetsNative = null;
      }
    }
    return _mm6SetGroupReceiptBudgetsNative;
  }

  /// The group's shared name (NGC name / conference title); returns bytes
  /// written, 0 when unknown.
  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, int)
      getGroupNameNative = _lib.lookupFunction<
          _get_group_name_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_group_name');

  late final int Function(
          int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>, int)
      getGroupChatIdFromStorageNative = _lib.lookupFunction<
          _get_group_chat_id_from_storage_c,
          int Function(int, ffi.Pointer<pkgffi.Utf8>, ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_get_group_chat_id_from_storage');

  // ============================================================================
  // Tox Profile Encryption/Decryption FFI Bindings
  // ============================================================================

  late final int Function(ffi.Pointer<ffi.Uint8>, int) isDataEncryptedNative =
      _lib.lookupFunction<
          _is_data_encrypted_c,
          int Function(
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_is_data_encrypted');

  late final int Function(ffi.Pointer<ffi.Uint8>, int, ffi.Pointer<ffi.Uint8>,
          int, ffi.Pointer<ffi.Uint8>, int) passEncryptNative =
      _lib.lookupFunction<
          _pass_encrypt_c,
          int Function(ffi.Pointer<ffi.Uint8>, int, ffi.Pointer<ffi.Uint8>, int,
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_pass_encrypt');

  late final int Function(ffi.Pointer<ffi.Uint8>, int, ffi.Pointer<ffi.Uint8>,
          int, ffi.Pointer<ffi.Uint8>, int) passDecryptNative =
      _lib.lookupFunction<
          _pass_decrypt_c,
          int Function(ffi.Pointer<ffi.Uint8>, int, ffi.Pointer<ffi.Uint8>, int,
              ffi.Pointer<ffi.Uint8>, int)>('tim2tox_ffi_pass_decrypt');

  late final int Function(ffi.Pointer<ffi.Uint8>, int, ffi.Pointer<ffi.Uint8>,
          int, ffi.Pointer<ffi.Int8>, int) extractToxIdFromProfileNative =
      _lib.lookupFunction<
          _extract_tox_id_from_profile_c,
          int Function(
              ffi.Pointer<ffi.Uint8>,
              int,
              ffi.Pointer<ffi.Uint8>,
              int,
              ffi.Pointer<ffi.Int8>,
              int)>('tim2tox_ffi_extract_tox_id_from_profile');

  /// Test-only: Inject a raw JSON callback string into the Dart ReceivePort.
  /// The JSON must match the format expected by NativeLibraryManager._handleNativeMessage.
  /// Returns 1 on success, 0 on failure.
  late final int Function(ffi.Pointer<pkgffi.Utf8>) injectCallbackNative =
      _lib.lookupFunction<
          _inject_callback_c,
          int Function(
              ffi.Pointer<pkgffi.Utf8>)>('tim2tox_ffi_inject_callback');

  // ============================================================================
  // Test-only: virtual clock + manual iteration.
  //
  // [setTestMode] enables/disables test mode for a specific instance. While
  // enabled, the C++ side suspends the instance's per-instance event_thread so
  // the test harness can drive iteration directly via [iterateInstance].
  //
  // [setVirtualTimeMs] sets the process-global virtual clock value consulted
  // by the C++ layer instead of wall time. Always pass a monotonically
  // non-decreasing value.
  //
  // [iterateInstance] runs one iteration of the given Tox instance under the
  // current virtual clock value.
  //
  // All three return 0 on success, non-zero on failure (e.g. unknown
  // instance_id).
  // ============================================================================
  late final int Function(int, int) setTestModeNative =
      _lib.lookupFunction<_set_test_mode_c, int Function(int, int)>(
          'tim2tox_ffi_set_test_mode');
  late final int Function(int) setVirtualTimeMsNative =
      _lib.lookupFunction<_set_virtual_time_ms_c, int Function(int)>(
          'tim2tox_ffi_set_virtual_time_ms');
  late final int Function(int) iterateInstanceNative =
      _lib.lookupFunction<_iterate_instance_c, int Function(int)>(
          'tim2tox_ffi_iterate_instance');
  late final int Function(int) setDefaultTestModeNative =
      _lib.lookupFunction<_set_default_test_mode_c, int Function(int)>(
          'tim2tox_ffi_set_default_test_mode');

  /// Enable or disable test mode for [instanceId]. When enabled, the C++ side
  /// suspends that instance's event_thread; the test harness must drive
  /// iteration manually via [iterateInstance] and advance the virtual clock
  /// via [setVirtualTimeMs]. Returns 0 on success.
  int setTestMode(int instanceId, bool enabled) =>
      setTestModeNative(instanceId, enabled ? 1 : 0);

  /// Set the process-global virtual clock value (milliseconds). Must be
  /// monotonically non-decreasing across calls. Returns 0 on success.
  ///
  /// Note: the C export takes a uint64. Dart [int] is 64-bit signed on the VM
  /// but the FFI marshalling treats this slot as unsigned, so callers can pass
  /// any non-negative value safely without manual bigint handling.
  int setVirtualTimeMs(int timeMs) => setVirtualTimeMsNative(timeMs);

  /// Run one iteration of [instanceId] under the current virtual clock value.
  /// Returns 0 on success.
  int iterateInstance(int instanceId) => iterateInstanceNative(instanceId);

  /// Set the process-global default test_mode flag. New instances created
  /// AFTER this call inherit the flag, so InitSDK never spawns event_thread.
  /// Required for tests whose flows depend on event_thread's task_queue
  /// (signaling, etc.) — they must be driven entirely from Dart.
  /// Returns 0 on success.
  int setDefaultTestMode(bool enabled) =>
      setDefaultTestModeNative(enabled ? 1 : 0);

  int avConferenceSendAudioFrame(
    int instanceId,
    String groupId,
    ffi.Pointer<ffi.Int16> pcm,
    int sampleCount,
    int channels,
    int samplingRate,
  ) {
    final groupIdPointer = groupId.toNativeUtf8();
    try {
      return avConferenceSendAudioFrameNative(
        instanceId,
        groupIdPointer,
        pcm,
        sampleCount,
        channels,
        samplingRate,
      );
    } finally {
      pkgffi.malloc.free(groupIdPointer);
    }
  }

  int avConferenceEnable(int instanceId, String groupId) {
    final groupIdPointer = groupId.toNativeUtf8();
    try {
      return avConferenceEnableNative(instanceId, groupIdPointer);
    } finally {
      pkgffi.malloc.free(groupIdPointer);
    }
  }

  int avConferenceDisable(int instanceId, String groupId) {
    final groupIdPointer = groupId.toNativeUtf8();
    try {
      return avConferenceDisableNative(instanceId, groupIdPointer);
    } finally {
      pkgffi.malloc.free(groupIdPointer);
    }
  }

  /// Returned by [avConferenceIsEnabled] when the native library predates the
  /// export, i.e. the question could not be put at all. Distinct from native's
  /// own -1 ("nothing to answer about": unknown group / not a conference),
  /// because a caller may safely act on that answer but not on this one.
  static const int conferenceAudioStateUnavailable = -2;

  /// 1 = conference audio is on, 0 = a known conference with it off,
  /// -1 = nothing to answer about, [conferenceAudioStateUnavailable] = the
  /// export is missing.
  int avConferenceIsEnabled(int instanceId, String groupId) {
    final groupIdPointer = groupId.toNativeUtf8();
    try {
      return avConferenceIsEnabledNative(instanceId, groupIdPointer);
    } on ArgumentError {
      return conferenceAudioStateUnavailable;
    } finally {
      pkgffi.malloc.free(groupIdPointer);
    }
  }

  int avConferenceMute(int instanceId, String groupId, bool muted) {
    final groupIdPointer = groupId.toNativeUtf8();
    try {
      return avConferenceMuteNative(
        instanceId,
        groupIdPointer,
        muted ? 1 : 0,
      );
    } finally {
      pkgffi.malloc.free(groupIdPointer);
    }
  }

  int sendAvatar(int instanceId, String userId, Uint8List avatarData) {
    if (avatarData.isEmpty) {
      throw ArgumentError.value(
        avatarData,
        'avatarData',
        'must not be empty; use deleteAvatar for removal',
      );
    }
    final userIdPointer = userId.toNativeUtf8();
    final dataPointer = pkgffi.malloc<ffi.Uint8>(avatarData.length);
    dataPointer.asTypedList(avatarData.length).setAll(0, avatarData);
    try {
      return sendAvatarNative(
        instanceId,
        userIdPointer,
        dataPointer,
        avatarData.length,
      );
    } finally {
      pkgffi.malloc.free(dataPointer);
      pkgffi.malloc.free(userIdPointer);
    }
  }

  int deleteAvatar(int instanceId, String userId) {
    final userIdPointer = userId.toNativeUtf8();
    try {
      return deleteAvatarNative(instanceId, userIdPointer);
    } finally {
      pkgffi.malloc.free(userIdPointer);
    }
  }

  int dismissGroup(int instanceId, String groupId) {
    final groupIdPointer = groupId.toNativeUtf8();
    try {
      return dismissGroupNative(instanceId, groupIdPointer);
    } finally {
      pkgffi.malloc.free(groupIdPointer);
    }
  }

  /// Convenience wrapper for injectCallbackNative that handles string conversion.
  int injectCallback(String jsonCallback) {
    final ptr = jsonCallback.toNativeUtf8();
    try {
      return injectCallbackNative(ptr);
    } finally {
      pkgffi.malloc.free(ptr);
    }
  }

  /// Set unified log file path for C++ layer (call before init). Disables C++ console output.
  void setLogFile(String path) {
    final ptr = path.toNativeUtf8();
    try {
      setLogFileNative(ptr);
    } finally {
      pkgffi.malloc.free(ptr);
    }
  }

  /// Open the tim2tox FFI library
  ///
  /// Tries to load the library from the executable directory first,
  /// then falls back to system library search path.
  /// Supports multiple platforms: macOS, Linux, Windows, Android, iOS
  static Tim2ToxFfi open() {
    _libraryOpened = true;
    final overridePath = _libraryPathOverride;
    if (overridePath != null) {
      final library = File(overridePath);
      if (!library.existsSync()) {
        throw StateError('Configured Tim2Tox FFI library is unavailable.');
      }
      try {
        return Tim2ToxFfi._(ffi.DynamicLibrary.open(overridePath));
      } catch (_) {
        throw StateError('Configured Tim2Tox FFI library could not be opened.');
      }
    }

    if (Platform.isMacOS) {
      return _openMacOS();
    } else if (Platform.isLinux) {
      return _openLinux();
    } else if (Platform.isWindows) {
      return _openWindows();
    } else if (Platform.isAndroid) {
      return _openAndroid();
    } else if (Platform.isIOS) {
      return _openIOS();
    } else {
      throw UnsupportedError(
          'Unsupported platform: ${Platform.operatingSystem}');
    }
  }

  /// Open library on macOS
  static Tim2ToxFfi _openMacOS() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final libName = 'libtim2tox_ffi.dylib';

    // Try absolute path from project root (for development/testing)
    final projectRootPaths = [
      '${exeDir.path}/../../tim2tox/build/ffi/$libName',
      '${exeDir.path}/../../../tim2tox/build/ffi/$libName',
    ];

    for (final libPath in projectRootPaths) {
      final libFile = File(libPath);
      if (libFile.existsSync()) {
        try {
          return Tim2ToxFfi._(ffi.DynamicLibrary.open(libFile.absolute.path));
        } catch (e) {
          // Continue to next path if this one fails
          continue;
        }
      }
    }

    // Try executable directory first
    final exeLib = File('${exeDir.path}/$libName');
    if (exeLib.existsSync()) {
      return Tim2ToxFfi._(ffi.DynamicLibrary.open(exeLib.path));
    }

    // Try application bundle (for packaged apps)
    try {
      final bundlePath = '${exeDir.path}/../Frameworks/$libName';
      final bundleLib = File(bundlePath);
      if (bundleLib.existsSync()) {
        return Tim2ToxFfi._(ffi.DynamicLibrary.open(bundleLib.path));
      }
    } catch (_) {}

    // Fallback to system library search path
    return Tim2ToxFfi._(ffi.DynamicLibrary.open(libName));
  }

  /// Open library on Linux
  static Tim2ToxFfi _openLinux() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final libName = 'libtim2tox_ffi.so';

    // Try executable directory first
    final exeLib = File('${exeDir.path}/$libName');
    if (exeLib.existsSync()) {
      return Tim2ToxFfi._(ffi.DynamicLibrary.open(exeLib.path));
    }

    // Try lib directory next to executable
    try {
      final libPath = '${exeDir.path}/../lib/$libName';
      final libFile = File(libPath);
      if (libFile.existsSync()) {
        return Tim2ToxFfi._(ffi.DynamicLibrary.open(libFile.path));
      }
    } catch (_) {}

    // Fallback to system library search path
    return Tim2ToxFfi._(ffi.DynamicLibrary.open(libName));
  }

  /// Open library on Windows
  static Tim2ToxFfi _openWindows() {
    final exeDir = File(Platform.resolvedExecutable).parent;
    final libName = 'tim2tox_ffi.dll';

    // Try executable directory first
    final exeLib = File('${exeDir.path}/$libName');
    if (exeLib.existsSync()) {
      return Tim2ToxFfi._(ffi.DynamicLibrary.open(exeLib.path));
    }

    // Try lib directory next to executable
    try {
      final libPath = '${exeDir.path}/../lib/$libName';
      final libFile = File(libPath);
      if (libFile.existsSync()) {
        return Tim2ToxFfi._(ffi.DynamicLibrary.open(libFile.path));
      }
    } catch (_) {}

    // Fallback to system library search path
    return Tim2ToxFfi._(ffi.DynamicLibrary.open(libName));
  }

  /// Open library on Android
  static Tim2ToxFfi _openAndroid() {
    final libName = 'libtim2tox_ffi.so';

    // On Android, libraries are typically in the app's native library directory
    // Flutter will handle this automatically, but we can also try explicit paths
    try {
      // Try system library path (Flutter's default)
      return Tim2ToxFfi._(ffi.DynamicLibrary.open(libName));
    } catch (e) {
      // If that fails, try generic system/vendor paths only (no app-specific path;
      // this library must not hardcode any client app package name).
      final possiblePaths = [
        '/system/lib/$libName',
        '/vendor/lib/$libName',
      ];

      for (final path in possiblePaths) {
        try {
          final libFile = File(path);
          if (libFile.existsSync()) {
            return Tim2ToxFfi._(ffi.DynamicLibrary.open(libFile.path));
          }
        } catch (_) {}
      }

      // Re-throw original error if all paths fail
      throw Exception('Failed to load $libName on Android: $e');
    }
  }

  /// Open library on iOS
  static Tim2ToxFfi _openIOS() {
    // On iOS the FFI artifact is embedded in the running app bundle's
    // Frameworks/ directory. dlopen of a *relative* path (e.g.
    // 'tim2tox_ffi.framework/tim2tox_ffi') is resolved against the process
    // working directory, not the bundle, so it does not reliably find an
    // embedded artifact. Resolve an absolute path from the executable location
    // instead — mirrors the macOS/Linux/Windows branches above.
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      '$exeDir/Frameworks/tim2tox_ffi.framework/tim2tox_ffi',
      '$exeDir/Frameworks/libtim2tox_ffi.dylib',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) {
        try {
          return Tim2ToxFfi._(ffi.DynamicLibrary.open(path));
        } catch (_) {
          // Try the next candidate.
        }
      }
    }

    // Last-ditch fallbacks: let dyld resolve by partial/leaf name.
    try {
      return Tim2ToxFfi._(
          ffi.DynamicLibrary.open('tim2tox_ffi.framework/tim2tox_ffi'));
    } catch (_) {}
    try {
      return Tim2ToxFfi._(ffi.DynamicLibrary.open('libtim2tox_ffi.dylib'));
    } catch (e) {
      throw Exception('Failed to load tim2tox_ffi on iOS: $e');
    }
  }
}
