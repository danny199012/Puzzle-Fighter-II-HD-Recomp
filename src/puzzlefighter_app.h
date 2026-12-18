// puzzlefighter - ReXGlue Recompiled Project
//
// Customize your app by overriding virtual hooks from rex::ReXApp.

#pragma once

#include <rex/cvar.h>
#include <rex/rex_app.h>

class PuzzleFighterApp : public rex::ReXApp {
 public:
  using rex::ReXApp::ReXApp;

  static std::unique_ptr<rex::ui::WindowedApp> Create(
      rex::ui::WindowedAppContext& ctx) {
    return std::unique_ptr<PuzzleFighterApp>(new PuzzleFighterApp(ctx, "puzzlefighter",
        PPCImageConfig));
  }

  // Report the full (purchased) XBLA license. The SDK's license_mask
  // defaults to 0, which XBLA titles read as the trial: this game then shows
  // "Unlock Full Game" and locks modes such as Training. A value given on the
  // command line or in a config file still wins.
  void OnPreSetup(rex::RuntimeConfig& config) override {
    (void)config;
    if (rex::cvar::GetFlagSource("license_mask") == rex::cvar::Source::kDefault) {
      rex::cvar::SetFlagByName("license_mask", "4294967295");  // all licenses
    }
  }

  // Override virtual hooks for customization:
  // void OnPostInitLogging() override {}
  // void OnLoadXexImage(std::string& xex_image) override {}
  // void OnPostLoadXexImage() override {}
  // void OnPostSetup() override {}
  // void OnCreateDialogs(rex::ui::ImGuiDrawer* drawer) override {}
  // std::unique_ptr<rex::ui::ImGuiDialog> CreateAchievementsOverlay() override;
  // std::unique_ptr<rex::ui::AchievementNotificationDialog>
  // CreateAchievementNotificationDialog() override;
  // void OnShutdown() override {}
  // void OnConfigurePaths(rex::PathConfig& paths) override {}
};
