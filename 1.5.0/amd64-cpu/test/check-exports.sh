#!/usr/bin/env bash
# Can a workspace be built from source against the installed packages?
#
# test/Dockerfile runs this in the test image. Releases up to 1.5.0-humble-5
# installed and ran, but exported /output/workspace/... paths from the build
# container, so CMake refused every project that linked to these packages
# (scripts/fix-export-paths.py).
set -eo pipefail
PREFIX=/opt/autoware/1.5.0
source "$PREFIX/setup.bash"

if grep -rlF --include='*.cmake' --include='*.pc' /output/workspace "$PREFIX"; then
    echo "error: the files above export paths of the build container" >&2
    exit 1
fi

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
check() {  # $1 = package, $2 = a header of it, rest = dependencies it leaves its users to find
    local package=$1 header=$2 dir="$work/$1" dep
    shift 2
    mkdir -p "$dir"
    if ! find "$PREFIX/include" -path "*/$header" | grep -q .; then
        echo "  $package: installed empty in this build, skipped"
        return 0
    fi
    echo "#include <$header>" > "$dir/use.cpp"
    cat > "$dir/CMakeLists.txt" <<CMAKE
cmake_minimum_required(VERSION 3.14)
project(use_$package CXX)
set(CMAKE_CXX_STANDARD 17)
find_package(ament_cmake REQUIRED)
find_package(Eigen3 REQUIRED)
$(for dep in "$package" "$@"; do echo "find_package($dep REQUIRED)"; done)
add_library(use OBJECT use.cpp)
ament_target_dependencies(use $package $*)
# Given exported targets, ament_target_dependencies uses only them, and
# nebula's targets in this release leave out their own include directories.
target_include_directories(use SYSTEM PRIVATE$(for dep in "$package" "$@"; do printf ' ${%s_INCLUDE_DIRS}' "$dep"; done))
target_link_libraries(use Eigen3::Eigen)
CMAKE
    cmake -S "$dir" -B "$dir/build" > "$dir/log" 2>&1 && ! grep -q "doesn't exist" "$dir/log" \
        && cmake --build "$dir/build" >> "$dir/log" 2>&1 \
        || { cat "$dir/log"; echo "error: cannot build against $package" >&2; return 1; }
    echo "  $package: ok"
}
failed=0
check autoware_pointcloud_preprocessor autoware/pointcloud_preprocessor/filter.hpp || failed=1
check nebula_decoders nebula_decoders/nebula_decoders_hesai/decoders/hesai_decoder.hpp || failed=1
check nebula_hw_interfaces nebula_hw_interfaces/nebula_hw_interfaces_hesai/hesai_hw_interface.hpp nebula_common || failed=1
check nebula_ros nebula_ros/hesai/hesai_ros_wrapper.hpp || failed=1
check eagleye_navigation eagleye_navigation/eagleye_navigation.hpp geometry_msgs sensor_msgs nmea_msgs rtklib_msgs eagleye_msgs tf2_ros tf2_geometry_msgs || failed=1
check llh_converter llh_converter/llh_converter.hpp || failed=1
exit $failed
