#!/usr/bin/env bash
##===----------------------------------------------------------------------===##
##
## This source file is part of the Swift open source project
##
## Copyright (c) 2026 Apple Inc. and the Swift project authors
## Licensed under Apache License v2.0 with Runtime Library Exception
##
## See http://swift.org/LICENSE.txt for license information
## See http://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
##
##===----------------------------------------------------------------------===##

# Installs the system dependencies needed to build and test llbuild in CI.
#
# Environment variables:
#   INSTALL_CMAKE=1  Also install the dependencies needed for the CMake build
#                    and the lit test suite (CMake, Ninja, lit, FileCheck).

set -e

# This script is not necessarily always run in a Docker container; add sudo if needed
if command -v sudo &> /dev/null && [ "$EUID" -ne 0 ] ; then
    sudo=sudo
else
    sudo=
fi

if [[ $(uname) == Darwin ]] ; then
    : # Everything needed is provided by Xcode
elif command -v apt-get >/dev/null 2>&1 ; then # bookworm, noble, jammy
    export DEBIAN_FRONTEND=noninteractive

    $sudo apt-get update -y

    # Build dependencies
    $sudo apt-get install -y libsqlite3-dev libncurses-dev

    if [[ "$INSTALL_CMAKE" == "1" ]] ; then
        $sudo apt-get install -y curl ninja-build python3 python3-venv llvm

        # The distribution-provided CMake may be too old (e.g. noble ships 3.28),
        # so install a pinned release from Kitware instead.
        case "$(uname -m)" in
            x86_64)
                cmake_arch=x86_64
                cmake_sha256=773cc679c3a7395413bd096523f8e5d6c39f8718af4e12eb4e4195f72f35e4ab
                ;;
            aarch64|arm64)
                cmake_arch=aarch64
                cmake_sha256=0634996f918b3bab11f45522899c81c987b09c9a64d15f6a0d2bb51c42099534
                ;;
            *)
                echo "Unsupported architecture for CMake install: $(uname -m)" >&2
                exit 1
                ;;
        esac
        cmake_tarball="cmake-4.1.2-linux-$cmake_arch.tar.gz"
        curl -fsSLO "https://github.com/Kitware/CMake/releases/download/v4.1.2/$cmake_tarball"
        echo "$cmake_sha256 $cmake_tarball" > "$cmake_tarball.sha256"
        sha256sum -c "$cmake_tarball.sha256"
        $sudo tar -xzf "$cmake_tarball" --strip-components=1 -C /usr/local
        rm -f "$cmake_tarball" "$cmake_tarball.sha256"
    fi
elif command -v dnf >/dev/null 2>&1 ; then # amazonlinux2023, rhel-ubi9
    $sudo dnf update -y

    # Build dependencies
    $sudo dnf install -y sqlite-devel ncurses-devel

    if [[ "$INSTALL_CMAKE" == "1" ]] ; then
        echo "INSTALL_CMAKE is not supported on this distribution" >&2
        exit 1
    fi
fi
