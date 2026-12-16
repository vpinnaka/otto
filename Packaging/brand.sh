# What the product is called, for the build scripts. Sourced, not run.
#
# The same values are in Sources/SweepCore/Support/Brand.swift for the code;
# Scripts/build-app.sh stops if the two disagree. To rename the product, change
# both files and rebuild. The source keeps its working name (Sweep) in module
# and type names, which nobody using the app sees.
BRAND_NAME="Otto"
BRAND_COMMAND="otto"
BRAND_ID_PREFIX="local.otto"
BRAND_BUNDLE_ID="$BRAND_ID_PREFIX.$BRAND_NAME"
