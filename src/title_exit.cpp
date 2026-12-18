// puzzlefighter - title exit handling
//
// "Return to Arcade" exits to the dashboard through XamLoaderLaunchTitle (or
// XamLoaderTerminateTitle). The ReXGlue SDK this project pins stops the guest
// threads there but leaves the window and process running, so the game hangs
// on a dead frame. A recompiled title has no dashboard to return to, so end
// the process the way closing the window does (ReXApp::OnClosing): flush the
// log and hard-exit.
//
// These definitions take the place of the SDK's exports of the same names:
// the recompiled code calls them directly, and a definition linked into the
// executable wins over the one in the SDK's shared library (ELF symbol
// interposition, and on Windows the import library is only searched for
// symbols that are still unresolved). This works with a prebuilt SDK.

#include <cstdlib>

#include <rex/logging.h>
#include <rex/ppc.h>

namespace {

[[noreturn]] void ExitTitleToHost(const char* reason) {
  REXLOG_INFO("{}; exiting.", reason);
  rex::FlushLogging();
  std::_Exit(0);
}

}  // namespace

// XamLoaderLaunchTitle(name, flags): a null name means "exit to the
// dashboard". A non-null name asks to relaunch a title, which this SDK
// revision does not support either (it only stops the guest), so exit too.
extern "C" REX_FUNC(__imp__XamLoaderLaunchTitle) {
  (void)base;
  ExitTitleToHost(ctx.r3.u32 == 0
                      ? "Title exited to the dashboard (XamLoaderLaunchTitle)"
                      : "Title requested a relaunch (XamLoaderLaunchTitle), "
                        "which is not supported");
}

extern "C" REX_FUNC(__imp__XamLoaderTerminateTitle) {
  (void)ctx;
  (void)base;
  ExitTitleToHost("Title terminated itself (XamLoaderTerminateTitle)");
}
