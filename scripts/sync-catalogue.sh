#!/bin/zsh
# Copies the live catalogue into the app bundle so both stay identical.
cd "${0:A:h}/.."
cp catalogue/v2.json Core/Sources/VisionHDMICore/Resources/catalogue.json
