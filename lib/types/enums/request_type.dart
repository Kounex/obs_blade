enum RequestType {
  /**
   * -----------------------------------------------------------------------
   * Requests which serve as 'getter' - we will get a response
   * with valueable information we want to use in the app so we
   * have a designated response class for it: types/classes/stream/responses
   * -----------------------------------------------------------------------
   */

  /// Returns the latest version of the plugin and the API
  ///
  /// No specified parameters
  GetVersion,

  /// Get a list of scenes in the currently active profile
  ///
  /// No specified parameters
  GetSceneList,

  /// Gets the current program scene. Read at `SceneTransitionStarted`: it
  /// already names the incoming scene, while `CurrentProgramSceneChanged`
  /// only fires once the transition ended
  ///
  /// No specified parameters
  GetCurrentProgramScene,

  /// Gets an array of canvases in OBS (obs-websocket 5.7+ / OBS 32.1+).
  ///
  /// No specified parameters
  GetCanvasList,

  /// Gets an array of all inputs in OBS.
  ///
  /// (Optional) {'inputKind': String } - Restrict the array to only inputs of the specified kind
  GetInputList,

  /// Gets the current volume setting of an input.
  ///
  /// {'inputName': String } - Name of the input to get the volume of
  GetInputVolume,

  /// Gets the audio mute state of an input.
  ///
  /// {'inputName': String } - Name of input to get the mute state of
  GetInputMute,

  /// Get configured special sources like Desktop Audio and Mic/Aux sources
  ///
  /// No specified parameters
  GetSpecialInputs,

  /// Get configured special sources like Desktop Audio and Mic/Aux sources
  ///
  /// No specified parameters
  GetSceneTransitionList,

  /// Gets information about the current scene transition.
  ///
  /// No specified parameters
  GetCurrentSceneTransition,

  /// Gets the scene transition overridden for a scene.
  ///
  /// { 'sceneName': String } - Name of the scene
  /// Response: transitionName / transitionDuration, null when not overridden
  GetSceneSceneTransitionOverride,

  /// Sets / removes (null) the scene transition overridden for a scene.
  /// Only the live preview-transition check against a real OBS sends it
  /// (`tool/obs_local/preview_transition_live_test.dart`)
  ///
  /// { 'sceneName': String, 'transitionName': String?, 'transitionDuration': int? }
  SetSceneSceneTransitionOverride,

  /// Sets the settings of the current scene transition (no event follows).
  /// Only the live preview-transition check sends it
  ///
  /// { 'transitionSettings': Object, 'overlay': bool? }
  SetCurrentSceneTransitionSettings,

  /// Moves (and releases) the studio-mode T-bar like a drag in OBS.
  /// Only the live preview-transition check sends it
  ///
  /// { 'position': double 0..1, 'release': bool? }
  SetTBarPosition,

  /// Gets a Base64-encoded screenshot of a source.
  ///
  /// The imageWidth and imageHeight parameters are treated as "scale to inner", meaning the smallest ratio
  /// will be used and the aspect ratio of the original resolution is kept. If imageWidth and imageHeight
  /// are not specified, the compressed image will use the full resolution of the source.
  ///
  /// { 'sourceName':	String } - Name of the source to take a screenshot of
  /// { 'imageFormat': String } - Image compression format to use. Use GetVersion to get compatible image formats
  /// (Optional) { 'imageHeight': int } - Height to scale the screenshot to - >= 8, <= 4096
  /// (Optional) { 'imageWidth': int } - Width to scale the screenshot to - >= 8, <= 4096
  /// (Optional) { 'imageCompressionQuality': int } - Compression ratio between -1 and 100 to write the image with. -1 is automatic, 1 is smallest file/most compression, 100 is largest file/least compression. Varies with image typeCompression quality to use. 0 for high compression, 100 for uncompressed. -1 to use "default" (whatever that means, idk)
  GetSourceScreenshot,

  /// Saves a screenshot of a source to the filesystem.
  ///
  /// The imageWidth and imageHeight parameters are treated as "scale to inner",
  /// meaning the smallest ratio will be used and the aspect ratio of the
  /// original resolution is kept. If imageWidth and imageHeight are not
  /// specified, the compressed image will use the full resolution of the source.
  ///
  /// { 'sourceName':	String } - Name of the source to take a screenshot of
  /// { 'imageFormat': String } - Image compression format to use. Use GetVersion to get compatible image formats
  /// { 'imageFilePath': String } - Path to save the screenshot file to. Eg. C:\Users\user\Desktop\screenshot.png
  /// (Optional) { 'imageHeight': int } - Height to scale the screenshot to - >= 8, <= 4096
  /// (Optional) { 'imageWidth': int } - Width to scale the screenshot to - >= 8, <= 4096
  /// (Optional) { 'imageCompressionQuality': int } - Compression ratio between -1 and 100 to write the image with. -1 is automatic, 1 is smallest file/most compression, 100 is largest file/least compression. Varies with image typeCompression quality to use. 0 for high compression, 100 for uncompressed. -1 to use "default" (whatever that means, idk)
  SaveSourceScreenshot,

  /// Gets the current directory that the record output is set to.
  ///
  /// No specified parameters
  GetRecordDirectory,

  /// Gets the status of the record output.
  ///
  /// No specified parameters
  GetRecordStatus,

  /// Gets the status of the stream output.
  ///
  /// No specified parameters
  GetStreamStatus,

  /// Gets whether studio is enabled.
  ///
  /// No specified parameters
  GetStudioModeEnabled,

  /// Gets an array of all scene collections
  ///
  /// No specified parameters
  GetSceneCollectionList,

  /// Gets an array of all profiles
  ///
  /// No specified parameters
  GetProfileList,

  /// Gets a parameter from the current profile's configuration.
  ///
  /// {'parameterCategory': String } - Category of the parameter to get
  /// {'parameterName': String } - Name of the parameter to get
  GetProfileParameter,

  /// Gets the current stream service settings (stream destination).
  ///
  /// No specified parameters
  GetStreamServiceSettings,

  /// Get the status of the OBS replay buffer
  ///
  /// No specified parameters
  GetReplayBufferStatus,

  /// Gets a list of all scene items in a scene.
  ///
  /// { 'sceneName': String } - Name of the scene to get the items of
  GetSceneItemList,

  /// Basically GetSceneItemList, but for groups.
  ///
  /// Using groups at all in OBS is discouraged, as they are very broken under the hood.
  ///
  /// { 'sceneName': String } - Name of the group to get the items of
  GetGroupSceneItemList,

  /// Gets the private settings of a scene item (per placement, group
  /// children included) - carries the source color the user assigned in
  /// OBS 32+ ('color-preset' / 'color'). Intentionally undocumented in
  /// obs-websocket but stable, shipped in 5.6.0. No event fires when the
  /// color changes - fetch alongside the scene-item list reads
  ///
  /// { 'sceneName': String, 'sceneItemId': int } - for group children the
  /// parent group's source name (same rule as the mutations)
  GetSceneItemPrivateSettings,

  /// Gets the default settings for an input kind.
  ///
  /// { 'inputKind': String } - Input kind to get the default settings for
  GetInputDefaultSettings,

  /// Gets statistics about OBS, obs-websocket, and the current session.
  ///
  /// No specified parameters
  GetStats,

  /// Gets the current video settings (base / output resolution, fps).
  ///
  /// No specified parameters
  GetVideoSettings,

  /// Gets the status of the virtualcam output.
  ///
  /// No specified parameters
  GetVirtualCamStatus,

  /// Gets an array of all hotkey names in OBS
  ///
  /// No specified parameters
  GetHotkeyList,

  /// Gets the audio sync offset of an input.
  ///
  /// Note: The audio sync offset can be negative too!
  ///
  /// { 'inputName': String } - Name of the input to get the audio sync offset of
  GetInputAudioSyncOffset,

  /// Gets the audio balance of an input.
  ///
  /// {'inputName': String } - Name of the input to get the audio balance of
  GetInputAudioBalance,

  /// Gets the audio monitor type of an input.
  ///
  /// {'inputName': String } - Name of the input to get the audio monitor type of
  GetInputAudioMonitorType,

  /// Gets the status of a media input (state, duration, cursor)
  ///
  /// {'inputName': String } - Name of the media input
  GetMediaInputStatus,

  /// Gets the active and show state of a source (active = in program)
  ///
  /// {'sourceName': String } - Name of the source
  GetSourceActive,

  /// Gets the settings of an input (only values that differ from defaults)
  ///
  /// {'inputName': String } - Name of the input
  GetInputSettings,

  /// Gets an array of all of a source's filters.
  ///
  /// { 'sourceName': String } - Name of the source
  GetSourceFilterList,

  /// Gets the default settings for a filter kind.
  ///
  /// { 'filterKind': String } - Filter kind to get the default settings for
  GetSourceFilterDefaultSettings,

  /**
   * -----------------------------------------------------------------------
   * Requests which serve as 'setter' - we will set specific parameters
   * in our request to change something in OBS. We don't need the response
   * since we don't wait for information after this request, so no response
   * classes exist for those
   * -----------------------------------------------------------------------
   */

  /// Sets the current program scene.
  ///
  /// {'sceneName': String } - Scene to set as the current program scene
  SetCurrentProgramScene,

  /// Gets the current preview scene.
  ///
  /// Only available when studio mode is enabled.
  ///
  /// {'sceneName': String } - Scene to set as the current preview scene
  SetCurrentPreviewScene,

  /// Triggers OBS's Studio Mode Transition button (WebSocket v5.0+).
  TriggerStudioModeTransition,

  /// Sets the volume setting of an input.
  ///
  /// {'inputName': String } - Name of the input to set the volume of
  /// {'inputVolumeMul': double } - Volume setting in mul - >= 0, <= 20 - inputVolumeDb should be specified
  /// {'inputVolumeDb': double } - Volume setting in dB - >= -100, <= 26 - inputVolumeMul should be specified
  SetInputVolume,

  /// Sets the mute status of a specified source
  ///
  /// {'inputName': String } - Name of the input to set the mute state of
  /// {'inputMuted': bool } - Whether to mute the input or not
  SetInputMute,

  /// Sets the scene specific properties of a source. Unspecified properties will remain unchanged. Coordinates are relative to the item's parent (the scene or group it belongs to)
  ///
  /// {'sceneName': String } - Name of the scene the item is in
  /// {'sceneItemId': int } - Numeric ID of the scene item
  /// {'sceneItemEnabled': bool} - New enable state of the scene item
  SetSceneItemEnabled,

  /// Sets the lock state of a scene item (locked items can't be moved or
  /// resized in OBS' canvas).
  ///
  /// {'sceneName': String } - Name of the scene the item is in
  /// {'sceneItemId': int } - Numeric ID of the scene item
  /// {'sceneItemLocked': bool } - New lock state of the scene item
  SetSceneItemLocked,

  /// Toggles the status of the stream output.
  ///
  /// No specified parameters
  ToggleStream,

  /// Starts the stream output. Used behind the start confirmation instead of
  /// [ToggleStream] so a state change in the meantime can't invert the
  /// confirmed intent
  ///
  /// No specified parameters
  StartStream,

  /// Stops the stream output
  ///
  /// No specified parameters
  StopStream,

  /// Starts the record output
  ///
  /// No specified parameters
  StartRecord,

  /// Stops the record output
  ///
  /// No specified parameters
  StopRecord,

  /// Splits the current file being recorded into a new file (OBS 30.2+)
  ///
  /// No specified parameters
  SplitRecordFile,

  /// Adds a new chapter marker to the file currently being recorded - only
  /// the Hybrid MP4 format supports chapters (OBS 30.2+)
  ///
  /// (Optional) {'chapterName': String } - Name of the new chapter
  CreateRecordChapter,

  /// Toggles the status of the record output.
  ///
  /// No specified parameters
  ToggleRecord,

  /// Toggles pause on the record output.
  ///
  /// No specified parameters
  ToggleRecordPause,

  /// Sets the duration of the current scene transition, if it is not fixed.
  ///
  /// {'transitionDuration': int } - Duration in milliseconds - >= 50, <= 20000
  SetCurrentSceneTransitionDuration,

  /// Sets the current scene transition.
  ///
  /// Small note: While the namespace of scene transitions is generally unique, that uniqueness is not a guarantee as it is with other resources like inputs.
  ///
  /// {'transitionName': String } - Name of the transition to make active
  SetCurrentSceneTransition,

  /// Enables or disables studio mode
  ///
  /// {'studioModeEnabled': bool } - True == Enabled, False == Disabled
  SetStudioModeEnabled,

  /// Switches to a scene collection.
  ///
  /// Note: This will block until the collection has finished changing.
  ///
  /// {'sceneCollectionName': String } - Name of the scene collection to switch to
  SetCurrentSceneCollection,

  /// Switches to a profile.
  ///
  /// {'profileName': String } - Name of the profile to switch to
  SetCurrentProfile,

  /// Sets the current stream service settings (stream destination). Refused
  /// while streaming. The settings are merged while the type stays the same
  /// and saved into the current profile.
  ///
  /// {'streamServiceType': String } - Type of stream service to apply
  /// {'streamServiceSettings': Object } - Settings to apply to the service
  SetStreamServiceSettings,

  /// Toggles the state of the replay buffer output.
  ///
  /// No specified parameters
  ToggleReplayBuffer,

  /// Saves the contents of the replay buffer output.
  ///
  /// No specified parameters
  SaveReplayBuffer,

  /// Toggles the state of the virtualcam output.
  ///
  /// No specified parameters
  ToggleVirtualCam,

  /// Triggers a hotkey using its name. See GetHotkeyList
  ///
  /// {'hotkeyName': String } - Name of the hotkey to trigger
  TriggerHotkeyByName,

  /// Sets the audio sync offset of an input.
  ///
  /// {'inputName': String } - Name of the input to set the audio sync offset of
  /// {'inputAudioSyncOffset': int } - New audio sync offset in milliseconds - >= -950, <= 20000
  SetInputAudioSyncOffset,

  /// Sets the audio balance of an input.
  ///
  /// {'inputName': String } - Name of the input to set the audio balance of
  /// {'inputAudioBalance': double } - New audio balance value - >= 0.0, <= 1.0
  SetInputAudioBalance,

  /// Sets the audio monitor type of an input.
  ///
  /// {'inputName': String } - Name of the input to set the audio monitor type of
  /// {'monitorType': String } - Audio monitor type
  SetInputAudioMonitorType,

  /// Triggers an action on a media input (play, pause, restart, stop, ...)
  ///
  /// {'inputName': String } - Name of the media input
  /// {'mediaAction': String } - OBS_WEBSOCKET_MEDIA_INPUT_ACTION_*
  TriggerMediaInputAction,

  /// Sets the cursor position of a media input
  ///
  /// {'inputName': String } - Name of the media input
  /// {'mediaCursor': num } - New cursor position in milliseconds
  SetMediaInputCursor,

  /// Sets the settings of an input
  ///
  /// {'inputName': String } - Name of the input
  /// {'inputSettings': Object } - Settings to apply
  /// (Optional) {'overlay': bool } - true (default) = apply on top of the
  /// existing settings, false = reset to defaults first
  SetInputSettings,

  /// Sets the enable state of a source filter.
  ///
  /// {'sourceName': String } - Name of the source the filter is on
  /// {'filterName': String } - Name of the filter
  /// {'filterEnabled': bool } - New enable state of the filter
  SetSourceFilterEnabled,

  /// Sets the settings of a source filter.
  ///
  /// {'sourceName': String } - Name of the source the filter is on
  /// {'filterName': String } - Name of the filter to set the settings of
  /// {'filterSettings': Object } - Object of settings to apply
  /// (Optional) {'overlay': bool } - True == apply the settings on top of existing ones, False == reset the input to its defaults, then apply settings.
  SetSourceFilterSettings,

  /// Calls a request registered to a vendor - a third-party plugin or
  /// script (e.g. Aitum Vertical's `aitum-vertical-canvas`).
  ///
  /// {'vendorName': String } - Name of the vendor to use
  /// {'requestType': String } - The request type to call
  /// (Optional) {'requestData': Object } - Object containing appropriate request data
  CallVendorRequest,

  /// Sends a CustomEvent to every client identified with the General
  /// subscription (no delivery receipt - reaches only clients connected
  /// at that moment). Remote access pairing uses it for the standalone.
  ///
  /// {'eventData': Object } - Data payload to emit to all receivers
  BroadcastCustomEvent,
}
