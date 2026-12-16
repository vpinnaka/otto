# Shortcuts for the scripts in Scripts/. Needs only the Xcode Command Line Tools.

.PHONY: build test app dmg icon clean

# Stamps the SDK version into debug builds too; see Scripts/build-app.sh for why.
MINIMUM := $(shell /usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Packaging/Info.plist)
SDK := $(shell xcrun --show-sdk-version)
STAMP := -Xlinker -platform_version -Xlinker macos -Xlinker $(MINIMUM) -Xlinker $(SDK)

build:          ## Debug build of everything
	swift build $(STAMP)

test:           ## Run the unit tests
	Scripts/test.sh

app:            ## dist/<Name>.app (universal, ad-hoc signed)
	Scripts/build-app.sh

dmg: app        ## dist/<Name>-<version>.dmg
	Scripts/make-dmg.sh

icon:           ## Redraw Packaging/AppIcon.icns
	Scripts/make-icon.sh

clean:          ## Remove build output
	rm -rf .build dist
