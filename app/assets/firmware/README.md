# Bundled dongle firmware

Put a signed firmware file here to ship it inside the app, so **update firmware** works
without a network:

    tools/ota_sign.py sign ~/esp/builds/clipbridge/clipbridge.bin -o app/assets/firmware/clipbridge-v1.2.0.cbfw

The app offers the last `.cbfw` here by file name, so name them by version. `.cbfw` files
are git-ignored (each is ~0.6 MB); they're added at build time. See
[docs/development.md](../../../docs/development.md#firmware-updates).
