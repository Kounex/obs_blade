import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../shared/design/design.dart';
import '../../shared/general/base/adaptive_switch.dart';
import '../../shared/general/custom_sliver_list.dart';
import '../../shared/general/hive_builder.dart';
import '../../shared/general/themed/cupertino_sliver_navigation_bar.dart';
import '../../types/enums/hive_keys.dart';
import '../../types/enums/settings_keys.dart';
import '../../utils/build_flavor.dart';
import '../../utils/legal_links.dart';
import '../../utils/wake_lock_helper.dart';
import '../../utils/modal_handler.dart';
import '../../utils/routing_helper.dart';
import '../../utils/styling_helper.dart';
import 'widgets/action_block.dart/action_block.dart';
import 'widgets/action_block.dart/block_entry.dart';
import 'widgets/support_dialog/support_dialog.dart';
import 'widgets/version_stamp.dart';

class SettingsView extends StatelessWidget {
  const SettingsView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(
        controller:
            ModalRoute.of(context)!.settings.arguments as ScrollController,
        physics: StylingHelper.platformAwareScrollPhysics,
        slivers: <Widget>[
          const ThemedCupertinoSliverNavigationBar(
            largeTitle: Text('Settings'),
          ),
          HiveBuilder<dynamic>(
            hiveKey: HiveKeys.Settings,
            builder: (context, settingsBox, child) => CustomSliverList(
              children: [
                StaggeredEntrance(
                  scaleFrom: 0.985,
                  index: 0,
                  child: ActionBlock(
                    title: 'General',
                    blockEntries: [
                      BlockEntry(
                        leading: CupertinoIcons.device_phone_portrait,
                        title: 'Wake Lock',
                        help:
                            'Keeps the screen on while OBS Blade is open, so the dashboard and chat stay visible. When off, the auto-lock time from your phone settings applies as usual.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.WakeLock.name,
                            defaultValue: false,
                          ),
                          onChanged: (wakeLock) {
                            settingsBox.put(
                              SettingsKeys.WakeLock.name,
                              wakeLock,
                            );
                            applyWakeLockSetting();
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.loop,
                        title: 'Unlimited Retries',
                        help:
                            'When active, OBS Blade will try to reconnect to a lost OBS connection indefinitely instead of aborting when reaching a fixed amount of attempts.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.UnlimitedReconnects.name,
                            defaultValue: false,
                          ),
                          onChanged: (unlimitedReconnects) {
                            settingsBox.put(
                              SettingsKeys.UnlimitedReconnects.name,
                              unlimitedReconnects,
                            );
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.wifi,
                        title: 'Search on Start',
                        help:
                            'When active, the home screen looks for OBS in your local network each time it opens. To find it, OBS Blade tries the autodiscovery port on every address of your Wi-Fi network - some company or school networks flag that as a network scan. When off, search with the Search button in Autodiscover or by pulling down on the home screen.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.AutodiscoverOnStart.name,
                            defaultValue: true,
                          ),
                          onChanged: (autodiscoverOnStart) {
                            settingsBox.put(
                              SettingsKeys.AutodiscoverOnStart.name,
                              autodiscoverOnStart,
                            );
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.exclamationmark_bubble_fill,
                        title: 'Failure Alerts',
                        help:
                            'Shows a toast in the dashboard when a command sent to OBS (like switching scenes or muting a source) gets rejected or times out. The affected state is always re-synced from OBS either way - turn this off to only write such failures to the logs.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.CommandFailureToasts.name,
                            defaultValue: true,
                          ),
                          onChanged: (commandFailureToasts) {
                            settingsBox.put(
                              SettingsKeys.CommandFailureToasts.name,
                              commandFailureToasts,
                            );
                          },
                        ),
                      ),
                      const BlockEntry(
                        leading: CupertinoIcons.archivebox_fill,
                        title: 'Data Management',
                        navigateTo: SettingsTabRoutingKeys.DataManagement,
                      ),
                    ],
                  ),
                ),
                StaggeredEntrance(
                  scaleFrom: 0.985,
                  index: 1,
                  child: ActionBlock(
                    title: 'Dashboard',
                    description:
                        'Customisation allows you to change the UI of the dashboard view to add quick access buttons / features which are hidden in the menu bar by default.',
                    blockEntries: [
                      BlockEntry(
                        leading: CupertinoIcons.camera_on_rectangle_fill,
                        leadingSize: 28.0,
                        title: 'Streaming Mode',
                        help:
                            'Changes the whole layout of the dashboard to focus on scene preview and chat. Better to keep an overview of the most important part while streaming!',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.StreamingMode.name,
                            defaultValue: false,
                          ),
                          onChanged: (streamingMode) {
                            settingsBox.put(
                              SettingsKeys.StreamingMode.name,
                              streamingMode,
                            );
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.film,
                        leadingSize: 26.0,
                        title: 'Studio Mode',
                        help:
                            'Enables the awareness and usage of the Studio Mode in OBS Blade. Will expose additional settings / buttons in the dashboard and show preview and program next to each other in the scene preview.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.ExposeStudioControls.name,
                            defaultValue: false,
                          ),
                          onChanged: (exposeStudioControls) {
                            settingsBox.put(
                              SettingsKeys.ExposeStudioControls.name,
                              exposeStudioControls,
                            );
                          },
                        ),
                      ),
                      if (settingsBox.get(
                        SettingsKeys.ExposeStudioControls.name,
                        defaultValue: false,
                      ))
                        BlockEntry(
                          leading: CupertinoIcons.hand_point_right_fill,
                          leadingSize: 26.0,
                          title: 'Double Tap to Transition',
                          help:
                              'Studio Mode: a tap puts a scene in Preview right away, a quick second tap on the same scene sends it to Program with your OBS transition - like the Transition button.',
                          trailing: BaseAdaptiveSwitch(
                            value: settingsBox.get(
                              SettingsKeys.StudioDoubleTapTransition.name,
                              defaultValue: true,
                            ),
                            onChanged: (doubleTap) {
                              settingsBox.put(
                                SettingsKeys.StudioDoubleTapTransition.name,
                                doubleTap,
                              );
                            },
                          ),
                        ),
                      BlockEntry(
                        leading:
                            CupertinoIcons.arrow_right_arrow_left_square_fill,
                        leadingSize: 26.0,
                        title: 'Preview Transitions',
                        help:
                            'The scene preview plays the transition OBS uses (fade, swipe, slide, luma wipe, ...) when the scene changes instead of cutting. Stingers cut at their transition point since their video only exists on your OBS machine.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.AnimatePreviewTransitions.name,
                            defaultValue: true,
                          ),
                          onChanged: (animate) {
                            settingsBox.put(
                              SettingsKeys.AnimatePreviewTransitions.name,
                              animate,
                            );
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.table_fill,
                        leadingSize: 28.0,
                        title: 'Force Tablet Mode',
                        help:
                            'Elements in the Dashboard View will be displayed next to each other instead of being in tabs if the screen is big enough. If you want to you can set this manually.\n\nCAUTION: Will probably not fit your screen.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.EnforceTabletMode.name,
                            defaultValue: false,
                          ),
                          onChanged: (enforceTabletMode) {
                            settingsBox.put(
                              SettingsKeys.EnforceTabletMode.name,
                              enforceTabletMode,
                            );
                          },
                        ),
                      ),
                      const BlockEntry(
                        leading: CupertinoIcons.layers_fill,
                        title: 'Customisation',
                        navigateTo:
                            SettingsTabRoutingKeys.DashboardCustomisation,
                      ),
                    ],
                  ),
                ),
                StaggeredEntrance(
                  scaleFrom: 0.985,
                  index: 2,
                  child: ActionBlock(
                    title: 'Theme',
                    blockEntries: [
                      /// Custom themes are Pro - not in the FOSS build
                      if (!kFoss)
                        BlockEntry(
                          leading: CupertinoIcons.lab_flask_solid,
                          title: 'Custom Theme',
                          navigateTo: SettingsTabRoutingKeys.CustomTheme,
                          navigateToResult: Text(
                            settingsBox.get(
                                  SettingsKeys.CustomTheme.name,
                                  defaultValue: false,
                                )
                                ? 'Active'
                                : 'Inactive',
                          ),
                        ),
                      BlockEntry(
                        leading: CupertinoIcons.moon_circle_fill,
                        leadingSize: 30.0,
                        title: 'True Dark Mode',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.TrueDark.name,
                            defaultValue: false,
                          ),
                          enabled: !settingsBox.get(
                            SettingsKeys.CustomTheme.name,
                            defaultValue: false,
                          ),
                          disabledChangeInfo:
                              'This setting has no effect and can\'t be changed while Custom Theme is active',
                          onChanged: (trueDark) {
                            settingsBox.put(
                              SettingsKeys.TrueDark.name,
                              trueDark,
                            );
                          },
                        ),
                      ),

                      /// Stays mounted - [ActionBlock] animates the row in /
                      /// out (AnimatedSize) when True Dark flips
                      BlockEntry(
                        visible: settingsBox.get(
                          SettingsKeys.TrueDark.name,
                          defaultValue: false,
                        ),
                        leading: CupertinoIcons.drop_fill,
                        title: 'Reduce Smearing',
                        help:
                            'Only relevant for OLED displays. Using a fully black background might cause smearing while scrolling so this option will apply a slightly lighter background color.\n\nCAUTION: Might drain "more" battery.',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.ReduceSmearing.name,
                            defaultValue: false,
                          ),
                          enabled: !settingsBox.get(
                            SettingsKeys.CustomTheme.name,
                            defaultValue: false,
                          ),
                          disabledChangeInfo:
                              'This setting has no effect and can\'t be changed while Custom Theme is active',
                          onChanged: (reduceSmearing) {
                            settingsBox.put(
                              SettingsKeys.ReduceSmearing.name,
                              reduceSmearing,
                            );
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.rectangle_stack_fill,
                        title: 'Bars & Sheets',
                        help:
                            'How the top bars, the tab bar, sheets and pop-ups are drawn.\n\nGlass blurs what\'s behind them. Clear and Solid skip the blur, which can make scrolling smoother on some Android phones - Clear stays slightly see-through, Solid is fully opaque.',
                        below: CupertinoSlidingSegmentedControl<SurfaceStyle>(
                          groupValue: SurfaceStyle.fromSetting(
                            settingsBox.get(SettingsKeys.SurfaceStyle.name),
                          ),
                          children: const {
                            SurfaceStyle.glass: Text('Glass'),
                            SurfaceStyle.clear: Text('Clear'),
                            SurfaceStyle.solid: Text('Solid'),
                          },
                          onValueChanged: (style) {
                            if (style == null) return;
                            settingsBox.put(
                              SettingsKeys.SurfaceStyle.name,
                              style.name,
                            );
                          },
                        ),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.wand_stars,
                        leadingSize: 30.0,
                        title: 'Force non native UI',
                        help:
                            'OBS Blade started out with mostly using iOS UI components. It is now somewhat adaptive and should be platform agnostic to some degree.\n\nIf, for whatever reason, you want to use the non native elements, turn this on!',
                        trailing: BaseAdaptiveSwitch(
                          value: settingsBox.get(
                            SettingsKeys.ForceNonNativeElements.name,
                            defaultValue: false,
                          ),
                          onChanged: (forceNonNativeElements) {
                            settingsBox.put(
                              SettingsKeys.ForceNonNativeElements.name,
                              forceNonNativeElements,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                StaggeredEntrance(
                  scaleFrom: 0.985,
                  index: 3,
                  child: ActionBlock(
                    title: 'Misc',
                    blockEntries: [
                      BlockEntry(
                        leading: CupertinoIcons.info_circle_fill,
                        title: 'About',
                        navigateTo: SettingsTabRoutingKeys.About,
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.chat_bubble_text_fill,
                        title: 'FAQ | Help',
                        navigateTo: SettingsTabRoutingKeys.FAQ,
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.book_fill,
                        title: 'Intro Slides',
                        navigateTo: AppRoutingKeys.Intro,
                        rootNavigation: true,
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.doc_person_fill,
                        title: 'Privacy Policy',
                        onTap: () => openLegalPage(context, kPrivacyPolicyUri),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.doc_text_fill,
                        title: 'Imprint',
                        onTap: () => openLegalPage(context, kImprintUri),
                      ),
                      BlockEntry(
                        leading: CupertinoIcons.square_list_fill,
                        title: 'Logs',
                        navigateTo: SettingsTabRoutingKeys.Logs,
                      ),
                    ],
                  ),
                ),
                StaggeredEntrance(
                  scaleFrom: 0.985,
                  index: 4,
                  child: ActionBlock(
                    title: 'Support',
                    descriptionWidget: Center(
                      child: VersionStamp(
                        style: Theme.of(context).textTheme.bodySmall!.copyWith(
                          color: Theme.of(
                            context,
                          ).extension<AppTextColors>()!.textTertiary,
                        ),
                      ),
                    ),
                    blockEntries: [
                      if (!kFoss)
                        BlockEntry(
                          leading: CupertinoIcons.bolt_fill,
                          title: 'OBS Blade Pro',
                          navigateTo: SettingsTabRoutingKeys.Pro,
                          navigateToResult: Text(
                            (settingsBox.get(
                                      SettingsKeys.BoughtPro.name,
                                      defaultValue: false,
                                    )
                                    as bool)
                                ? 'Active'
                                : 'Inactive',
                          ),
                        ),
                      BlockEntry(
                        leading: CupertinoIcons.gift_fill,
                        title: 'Tip Jar',

                        /// FOSS: no in-app purchases - Buy Me a Coffee
                        /// instead (opened like the legal pages)
                        onTap: kFoss
                            ? () => openLegalPage(context, kBuyMeACoffeeUri)
                            : () => ModalHandler.showBaseDialog(
                                context: context,
                                barrierDismissible: true,
                                dialogWidget: const SupportDialog(
                                  title: 'Tips',
                                  icon: CupertinoIcons.gift_fill,
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
