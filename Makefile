# make           build (Debug)
# make run       build and launch the Debug app
# make install   Release build into /Applications, then relaunch
# make shots     README screenshots
APP_NAME := Lapis
DERIVED := build

.PHONY: project build run install clean shots promo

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
# Sample tones and the free Groq setup are passed for the run only: your own settings stay as they are.
shots: build
	# Sample data made again, so "today" and the streak are about today.
	rm -f "$(HOME)/Library/Application Support/com.fcappa.$(APP_NAME)/Demo.store" "$(HOME)/Library/Application Support/com.fcappa.$(APP_NAME)/Demo.store-shm" "$(HOME)/Library/Application Support/com.fcappa.$(APP_NAME)/Demo.store-wal"
	$(DERIVED)/Build/Products/Debug/$(APP_NAME).app/Contents/MacOS/$(APP_NAME) -AppleLanguages '(en)' -AppleLocale en_GB \
		-demoData YES -meetingsFolder "$(CURDIR)/.github/demo-meetings" -shots "$(CURDIR)/.github/screens" \
		-openMeeting "$(CURDIR)/.github/demo-meetings/2026-11-13 10.30 Pricing review.md" \
		-pages home,meetings,style,stats \
		-speechEngine groq -textService groq \
		-appTones '{ "com.hnc.Discord" = casual; "com.google.Chrome" = normal; "com.linear" = normal; "com.apple.mail" = formal; "com.apple.MobileSMS" = veryCasual; "com.apple.Notes" = normal; "net.whatsapp.WhatsApp" = casual; "com.apple.Terminal" = exact; }'

# The promo images in brand/promo, from the shots above and brand/screenshots/iphone (needs Google Chrome).
promo:
	python3 brand/render.py
