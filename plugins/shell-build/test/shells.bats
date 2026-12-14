#!/usr/bin/env bats

load test_helper

export SHELL_BUILD_CACHE_PATH="$TMP/cache"
export MAKE=make
export MAKE_OPTS="-j 2"

setup() {
  ensure_not_found_in_path aria2c
  mkdir -p "$TMP/source" "$SHELL_BUILD_CACHE_PATH" "$INSTALL_ROOT"
  stub curl false
}

executable() {
  mkdir -p "${1%/*}"
  cat > "$1"
  chmod +x "$1"
}

cache_source() {
  local name="$1"
  tar czf "$SHELL_BUILD_CACHE_PATH/$name.tar.gz" -C "$TMP/source" "$name"
}

@test "ksh builds and installs through its package driver" {
  executable "$TMP/source/ksh-test/bin/package" <<'SH'
#!/bin/sh
test "$AST_NO_DYLIB" = 1 || exit 1
case "$1" in
  make) touch built ;;
  install)
    test -f built || exit 1
    mkdir -p "$2/bin"
    printf '#!/bin/sh\necho ksh-installed\n' > "$2/bin/ksh"
    chmod +x "$2/bin/ksh"
    ;;
  *) exit 1 ;;
esac
SH
  cache_source ksh-test

  run_inline_definition <<'DEF'
install_package "ksh-test" "https://example.com/ksh-test.tar.gz" ksh
DEF

  assert_success
  run "$INSTALL_ROOT/bin/ksh"
  assert_success "ksh-installed"
}

@test "a failed ksh build never runs the install step" {
  executable "$TMP/source/ksh-test/bin/package" <<'SH'
#!/bin/sh
case "$1" in
  make) exit 42 ;;
  install) touch "$2/should-not-install" ;;
esac
SH
  cache_source ksh-test

  run_inline_definition <<'DEF'
install_package "ksh-test" "https://example.com/ksh-test.tar.gz" ksh
DEF

  assert_failure
  refute [ -e "$INSTALL_ROOT/should-not-install" ]
}

@test "lksh builds the legacy executable from a mksh source directory" {
  executable "$TMP/source/mksh/Build.sh" <<'SH'
#!/bin/sh
test "$1" = -L || exit 1
printf '#!/bin/sh\necho lksh-installed\n' > lksh
SH
  cache_source mksh
  mv "$SHELL_BUILD_CACHE_PATH/mksh.tar.gz" "$SHELL_BUILD_CACHE_PATH/lksh-test.tar.gz"

  run_inline_definition <<'DEF'
install_nightly_package "lksh-test" "https://example.com/mksh.tar.gz" mksh lksh bin_install
DEF

  assert_success
  run "$INSTALL_ROOT/bin/lksh"
  assert_success "lksh-installed"
  refute [ -e "$INSTALL_ROOT/bin/mksh" ]
}

@test "posh regenerates bootstrap files with the selected version" {
  mkdir -p "$TMP/source/posh-0.14.6"
  echo 'define(POSH_VERSION, stale)' > "$TMP/source/posh-0.14.6/acinclude.m4"
  cache_source posh-0.14.6

  # Bootstrap must correct the archive's version before generating configure.
  stub autoreconf '--force --install : grep -qx "define(POSH_VERSION, 0.14.6)" acinclude.m4 && touch configure && chmod +x configure'
  stub make true "install : cp acinclude.m4 '$INSTALL_ROOT/version'"
  stub brew false

  run_inline_definition <<'DEF'
install_package "posh-0.14.6" "https://example.com/posh.tar.gz" posh
DEF

  assert_success
  unstub autoreconf
  unstub make
  run cat "$INSTALL_ROOT/version"
  assert_success "define(POSH_VERSION, 0.14.6)"
}

@test "tcsh receives shell options in a custom definition" {
  export SHELL_CONFIGURE_OPTS="--enable-test-option"
  export SHELL_MAKE_OPTS="BUILD_FLAG=1"
  export SHELL_MAKE_INSTALL_OPTS="INSTALL_FLAG=1"
  executable "$TMP/source/tcsh-test/configure" <<'SH'
#!/bin/sh
case "$*" in
  *--enable-test-option*) exit 0 ;;
  *) exit 1 ;;
esac
SH
  cache_source tcsh-test
  stub brew false
  stub make '-j 2 BUILD_FLAG=1 : true' "install INSTALL_FLAG=1 : touch '$INSTALL_ROOT/installed'"

  run_inline_definition <<'DEF'
install_package "tcsh-test" "https://example.com/tcsh-test.tar.gz"
DEF

  assert_success
  unstub make
  assert [ -e "$INSTALL_ROOT/installed" ]
}

@test "CMake honors shell build options and an installation path with spaces" {
  export INSTALL_ROOT="$TMP/install with spaces"
  export SHELL_CMAKE_OPTS="-DWITH_DOCS=OFF"
  export SHELL_MAKE_OPTS="VERBOSE=1"
  mkdir -p "$TMP/source/fish-test"
  cache_source fish-test

  executable "$TMP/bin/cmake" <<'SH'
#!/bin/sh
case "$1" in
  -S)
    mkdir -p build
    for arg; do
      case "$arg" in
        -DCMAKE_INSTALL_PREFIX=*) printf '%s\n' "${arg#*=}" > build/prefix ;;
        -DWITH_DOCS=OFF) touch build/no-docs ;;
      esac
    done
    ;;
  --build)
    test -f build/no-docs || exit 1
    test "$*" = '--build build -- -j 2 VERBOSE=1' || exit 1
    touch build/built
    ;;
  --install)
    test -f build/built || exit 1
    prefix=$(cat build/prefix)
    mkdir -p "$prefix/bin"
    printf '#!/bin/sh\necho fish-installed\n' > "$prefix/bin/fish"
    chmod +x "$prefix/bin/fish"
    ;;
  *) exit 1 ;;
esac
SH

  run_inline_definition <<'DEF'
install_package "fish-test" "https://example.com/fish-test.tar.gz" cmake
DEF

  assert_success
  run "$INSTALL_ROOT/bin/fish"
  assert_success "fish-installed"
}

@test "a failed CMake build never runs the install step" {
  mkdir -p "$TMP/source/fish-test"
  cache_source fish-test
  stub cmake '-S . -B build * : true' '--build build -- -j 2 : false'

  run_inline_definition <<'DEF'
install_package "fish-test" "https://example.com/fish-test.tar.gz" cmake
DEF

  assert_failure
  unstub cmake
}
