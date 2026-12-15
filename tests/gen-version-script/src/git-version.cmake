set(GIT_VERSION_FILE "${OUTPUT_DIR}/git-version.cpp")
set(GIT_VERSION "9.9")
file(WRITE ${GIT_VERSION_FILE} "const char *PPSSPP_GIT_VERSION = \"9.9\";\n")
