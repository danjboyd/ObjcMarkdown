include $(GNUSTEP_MAKEFILES)/common.make

SUBPROJECTS = third_party/TextViewVimKitBuild third_party/GPUpdaterCore third_party/GPUpdaterUI third_party/gp-update-helper ObjcMarkdown ObjcMarkdownViewer ObjcMarkdownTests
ifneq ($(OMD_SKIP_TESTS),)
  SUBPROJECTS := $(filter-out ObjcMarkdownTests,$(SUBPROJECTS))
endif

OMD_RUNTIME_LIB_DIRS = $(CURDIR)/ObjcMarkdown/$(GNUSTEP_OBJ_DIR):$(CURDIR)/third_party/TextViewVimKitBuild/$(GNUSTEP_OBJ_DIR):$(CURDIR)/third_party/GPUpdaterCore/$(GNUSTEP_OBJ_DIR):$(CURDIR)/third_party/GPUpdaterUI/$(GNUSTEP_OBJ_DIR)

# MinGW's sys/types.h declares mode_t (unsigned short) and sets _MODE_T_;
# libdispatch's os/generic_win_base.h declares it again as int unless
# _MODE_T_ (current headers) or HAVE_MODE_T (older ones) is set. Including
# sys/types.h first and setting HAVE_MODE_T keeps the CRT's declaration and
# skips dispatch's with either version. Don't define _MODE_T_ here: that
# also hides the CRT's mode_t, and dispatch/io.h then fails.
# GNUstep base 1.32 marks some Foundation methods GS_NON_PORTABLE (among
# them the block-based sorts, which this code shares with the Mac build),
# and the deprecation warning that adds breaks OMD_WERROR=1 builds (#402).
# The macOS CI checks the same sources against Apple's Foundation, so the
# portability warning adds nothing here; base's documented switch turns it
# off. Earlier bases ignore the define.
export ADDITIONAL_CPPFLAGS += -DGS_SUPPRESS_NON_PORTABLE_CODE_WARNINGS=1

ifneq (,$(findstring mingw,$(GNUSTEP_HOST_OS)))
  export ADDITIONAL_OBJCFLAGS += -include sys/types.h -DHAVE_MODE_T=1
  export ADDITIONAL_CFLAGS += -include sys/types.h -DHAVE_MODE_T=1
endif

include $(GNUSTEP_MAKEFILES)/aggregate.make

# On Windows, each successful build is copied for the Start-menu launcher
# (MarkdownViewer-dev.ps1), which runs the copy, so a running app doesn't
# lock the DLLs the next build relinks. Not in CI (GitHub sets CI).
ifneq (,$(findstring mingw,$(GNUSTEP_HOST_OS)))
ifeq ($(CI),)
after-all::
	@bash "$(CURDIR)/scripts/windows/snapshot-dev-build.sh" \
	  "$(CURDIR)/ObjcMarkdownViewer/MarkdownViewer.app" "$(OMD_RUNTIME_LIB_DIRS)"
endif
endif

.PHONY: run
run: all
	. "$(GNUSTEP_MAKEFILES)/GNUstep.sh"; \
	case "$$(uname -s)" in \
		MINGW*|MSYS*|CYGWIN*) \
			PATH="$(OMD_RUNTIME_LIB_DIRS):$${PATH}"; \
			;; \
		*) \
			LD_LIBRARY_PATH="$(OMD_RUNTIME_LIB_DIRS):/usr/GNUstep/System/Library/Libraries$${LD_LIBRARY_PATH:+:$$LD_LIBRARY_PATH}"; \
			;; \
	esac; \
	openapp "$(CURDIR)/ObjcMarkdownViewer/MarkdownViewer.app" $(filter-out run,$(MAKECMDGOALS))
