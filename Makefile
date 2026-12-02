# make           build (Debug)
# make run       build and launch the Debug app
# make install   Release build into /Applications, then relaunch
# make shots     README screenshots
APP_NAME := Verbatim
DERIVED := build

.PHONY: project build run install clean shots

project:
	xcodegen generate --quiet

build: project
	xcodebuild -project $(APP_NAME).xcodeproj -scheme $(APP_NAME) -configuration Debug \
		-derivedDataPath $(DERIVED) -allowProvisioningUpdates -quiet build

run: build
	-pkill -x $(APP_NAME); sleep 0.3
	open $(DERIVED)/Build/Products/Debug/$(APP_NAME).app

install: project
	xcodebuild -project $(APP_NAME).xcodeproj -scheme $(APP_NAME) -configuration Release \
		-derivedDataPath $(DERIVED) -allowProvisioningUpdates -quiet build
	-pkill -x $(APP_NAME); sleep 0.3
	rm -rf /Applications/$(APP_NAME).app
	cp -R $(DERIVED)/Build/Products/Release/$(APP_NAME).app /Applications/
	open /Applications/$(APP_NAME).app

clean:
	rm -rf $(DERIVED)

# make shots     README screenshots from sample data, into .github/screens.
# Draws a window behind the desktop picture, so nothing shows on screen. Needs Screen Recording for the Debug app.
shots: build
	$(DERIVED)/Build/Products/Debug/$(APP_NAME).app/Contents/MacOS/$(APP_NAME) -AppleLanguages '(en)' -AppleLocale en_GB \
		-demoData YES -meetingsFolder "$(CURDIR)/.github/demo-meetings" -shots "$(CURDIR)/.github/screens" \
		-openMeeting "$(CURDIR)/.github/demo-meetings/2026-11-13 10.30 Pricing review.md" \
		-pages home,meetings,style,stats
