# X11 via $PKG_CONFIG first, then -lX11 probe. Components follow upstream
# FindX11 names: Xrandr, xf86vmode, Xinput, Xmultibuf, Xcomposite, Xcursor,
# Xdamage, Xdmcp, Xext, Xfixes, Xft, Xinerama, Xkbfile, Xmu, Xp, Xrender,
# Xt, Xtls, Xxf86dga, Xxf86misc, Xxf86vm. Each component with a pkg-config
# module sets X11_<comp>_FOUND, X11_<comp>_LIB and, when the module carries
# includes, X11_<comp>_INCLUDE_PATH. Imported targets X11::<comp> follow
# the same spelling. The Xext group (dpms/Dbe/Shm/shape/Sync) shares Xext.
if(DEFINED _CMAKE_REPL_FINDX11_INCLUDED)
  return()
endif()
set(_CMAKE_REPL_FINDX11_INCLUDED 1)

macro(_repl_x11_comp _comp _pc _lib _hdr)
  set(X11_${_comp}_FOUND FALSE)
  pkg_check_modules(_X11_${_comp}_PC ${_pc})
  if(_X11_${_comp}_PC_FOUND)
    set(X11_${_comp}_FOUND TRUE)
    set(X11_${_comp}_LIB "-l${_lib}")
    set(X11_${_comp}_INCLUDE_PATH "${_X11_${_comp}_PC_INCLUDE_DIRS}")
    if(NOT TARGET X11::${_comp})
      add_library(X11::${_comp} UNKNOWN IMPORTED)
      set_target_properties(X11::${_comp} PROPERTIES
        IMPORTED_LIBNAME "-l${_lib}"
        INTERFACE_INCLUDE_DIRECTORIES "${_X11_${_comp}_PC_INCLUDE_DIRS}")
    endif()
  elseif(_hdr)
    find_path(X11_${_comp}_INCLUDE_PATH ${_hdr})
    find_library(X11_${_comp}_LIB NAMES ${_lib})
    if(X11_${_comp}_INCLUDE_PATH AND X11_${_comp}_LIB)
      set(X11_${_comp}_FOUND TRUE)
      if(NOT TARGET X11::${_comp})
        add_library(X11::${_comp} UNKNOWN IMPORTED)
        set_target_properties(X11::${_comp} PROPERTIES
          IMPORTED_LOCATION "${X11_${_comp}_LIB}"
          INTERFACE_INCLUDE_DIRECTORIES "${X11_${_comp}_INCLUDE_PATH}")
      endif()
    endif()
  endif()
endmacro()

pkg_check_modules(_X11_PC x11)
if(_X11_PC_FOUND)
  set(X11_INCLUDE_DIR "${_X11_PC_INCLUDE_DIRS}")
  set(X11_INCLUDE_DIRS "${_X11_PC_INCLUDE_DIRS}")
  set(X11_LIBRARIES "-lX11")
  set(X11_FOUND TRUE)
else()
  check_library_exists(X11 XOpenDisplay "" HAVE_LIBX11)
  if(HAVE_LIBX11)
    set(X11_LIBRARIES "-lX11")
    set(X11_FOUND TRUE)
  endif()
endif()

# _comp _pc _lib _hdr ; empty _pc means header/library probe only.
_repl_x11_comp(Xrandr xrandr Xrandr X11/extensions/Xrandr.h)
_repl_x11_comp(xf86vmode xxf86vm Xxf86vm X11/extensions/xf86vmode.h)
set(X11_Xxf86vm_LIB "${X11_xf86vmode_LIB}")
if(X11_xf86vmode_FOUND)
  set(X11_Xxf86vm_FOUND TRUE)
endif()
_repl_x11_comp(Xinput xi Xi X11/extensions/XI.h)
_repl_x11_comp(Xmultibuf xmultibuf Xmultibuf "")
_repl_x11_comp(Xcomposite compositeproto Xcomposite X11/extensions/Xcomposite.h)
_repl_x11_comp(Xcursor xcursor Xcursor X11/Xcursor/Xcursor.h)
_repl_x11_comp(Xdamage damageproto Xdamage X11/extensions/Xdamage.h)
_repl_x11_comp(Xdmcp xdmcp Xdmcp "")
_repl_x11_comp(Xext xext Xext X11/extensions/Xext.h)
_repl_x11_comp(Xfixes fixesproto Xfixes X11/extensions/Xfixes.h)
_repl_x11_comp(Xft xft Xft X11/Xft/Xft.h)
_repl_x11_comp(Xinerama xineramaproto Xinerama X11/extensions/Xinerama.h)
_repl_x11_comp(Xkbfile kbproto Xkbfile "")
_repl_x11_comp(Xmu xmu Xmu "")
_repl_x11_comp(Xp xpprint Xp "")
_repl_x11_comp(Xrender xrender Xrender X11/extensions/Xrender.h)
_repl_x11_comp(Xt xt Xt "")
_repl_x11_comp(Xxf86dga xf86dga Xxf86dga "")
_repl_x11_comp(Xxf86misc xf86miscproto Xxf86misc "")

# Xext group shares the Xext library (upstream spelling).
if(X11_Xext_FOUND)
  foreach(_g dpms Dbe Shm shape Sync)
    set(X11_${_g}_FOUND TRUE)
  endforeach()
endif()

find_package_handle_standard_args(X11 REQUIRED_VARS X11_LIBRARIES)
if(X11_FOUND AND NOT TARGET X11::X11)
  add_library(X11::X11 UNKNOWN IMPORTED)
  set_target_properties(X11::X11 PROPERTIES
    IMPORTED_LIBNAME "-lX11"
    INTERFACE_INCLUDE_DIRECTORIES "${X11_INCLUDE_DIRS}")
endif()
