# The uib2 module payload is only the overlay tree (apps/... + common/... from this repo's overlay-src/ + src/).
# The full GUI copy is built ON THE CMU at install/arm time (g_build_uib2_tree in guard-lib.sh):
#   cp -a /jci/gui <mod>/gui  +  overlay on top  +  MANIFEST of the whole tree.
# Put overlay/ here (host: python3 tools/make_overlay.py) when building a bundle; see guard/docs/ROLLOUT.md.
# Never commit a full /jci/gui copy or stock Mazda files here.
