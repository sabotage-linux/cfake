# FindJNI stub: no JDK in the sabotage base system.
# Leaves JAVA_INCLUDE_PATH/JAVA_INCLUDE_PATH2 unset so callers
# correctly report "no JDK" and skip Java components.
set(JAVA_INCLUDE_PATH "")
set(JAVA_INCLUDE_PATH2 "")
set(JNI_FOUND FALSE)
