ARG ROS_DISTRO=jazzy
# Ubuntu release matching ROS_DISTRO (e.g. jazzy: noble, humble: jammy)
ARG UBUNTU=noble

###############################################################################
# Build stage: compile rmw_zenoh (and its vendored zenoh-c / zenoh-cpp) from source
FROM ros:${ROS_DISTRO}-ros-base AS builder
ARG ROS_DISTRO
ARG DEBIAN_FRONTEND=noninteractive

# rmw_zenoh repository, and the branch, tag or commit to build (default: the ROS_DISTRO branch)
ARG RMW_ZENOH_REPO=https://github.com/ros2/rmw_zenoh.git
ARG RMW_ZENOH_VERSION=${ROS_DISTRO}
# Additional zenoh-c cargo features, space separated (e.g. "stats")
ARG ZENOHC_EXTRA_FEATURES=""

WORKDIR /ws

# Fetch the sources. Only the router is needed: drop the test and security tools packages.
# Older rmw_zenoh versions silently ignore ZENOHC_EXTRA_FEATURES: fail instead.
RUN git clone ${RMW_ZENOH_REPO} src/rmw_zenoh \
    && git -C src/rmw_zenoh checkout ${RMW_ZENOH_VERSION} \
    && git -C src/rmw_zenoh log -1 --format='Building rmw_zenoh %H (%cd) %s' \
    && rm -rf src/rmw_zenoh/test_rmw_zenoh_cpp src/rmw_zenoh/zenoh_security_tools \
    && if [ -n "${ZENOHC_EXTRA_FEATURES}" ] \
          && ! grep -q ZENOHC_EXTRA_FEATURES src/rmw_zenoh/zenoh_cpp_vendor/CMakeLists.txt; then \
         echo "ERROR: rmw_zenoh ${RMW_ZENOH_VERSION} does not support ZENOHC_EXTRA_FEATURES" >&2; \
         exit 1; \
       fi

# Install the build dependencies (cargo, clang, ...), and record the apt packages
# that rmw_zenoh needs at run time, for the runtime stage
RUN apt-get update \
    && rosdep update --rosdistro ${ROS_DISTRO} \
    && rosdep install -y --from-paths src --ignore-src --rosdistro ${ROS_DISTRO} \
       -t buildtool -t build \
    && rosdep keys --from-paths src --ignore-src -t exec \
       | xargs rosdep resolve --rosdistro ${ROS_DISTRO} \
       | grep -v '^#' | tr ' ' '\n' | grep . | sort -u > /ws/runtime_deps.txt \
    && echo "Runtime dependencies:" && cat /ws/runtime_deps.txt \
    && rm -rf /var/lib/apt/lists/*

# Build. The zenoh-c (Rust) compilation takes a while.
# The static libzenohc.a (~57 MB) is only for linking, not needed at run time.
RUN . /opt/ros/${ROS_DISTRO}/setup.sh \
    && colcon build --merge-install --install-base /opt/rmw_zenoh \
       --event-handlers console_direct+ \
       --cmake-args -DCMAKE_BUILD_TYPE=Release -DBUILD_TESTING=OFF \
                    "-DZENOHC_EXTRA_FEATURES=${ZENOHC_EXTRA_FEATURES}" \
    && rm -f /opt/rmw_zenoh/opt/zenoh_cpp_vendor/lib/libzenohc.a

###############################################################################
# Runtime stage
FROM ubuntu:${UBUNTU}
ARG ROS_DISTRO
ARG DEBIAN_FRONTEND=noninteractive
ENV ROS_DISTRO=${ROS_DISTRO}
# Borrow the ROS 2 apt source (with its signing key embedded)
COPY --from=builder /usr/share/ros-apt-source/ros2.sources /etc/apt/sources.list.d/ros2.sources

# Non-root user that runs the router. Ubuntu 24.04 and later already ship
# an "ubuntu" user with UID 1000; create it on older bases.
ARG USERNAME=ubuntu
RUN id -u ${USERNAME} >/dev/null 2>&1 || useradd -m -s /bin/bash ${USERNAME}

# Upgrade and install the runtime dependencies of rmw_zenoh (ROS libraries, from apt)
COPY --from=builder /ws/runtime_deps.txt /tmp/runtime_deps.txt
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends \
       $(cat /tmp/runtime_deps.txt) \
    && rm -rf /var/lib/apt/lists/* /tmp/runtime_deps.txt

# rmw_zenoh built from source
COPY --from=builder /opt/rmw_zenoh /opt/rmw_zenoh

# Copy the zenoh_start.sh into the image and adjust permissions
COPY zenoh_start.sh /zenoh_start.sh
RUN chmod +x /zenoh_start.sh

# Switch from root to user
USER ${USERNAME}

WORKDIR /rmw_zenoh_router

# Default router configuration, baked in so the image runs on its own.
# Mount another file over it to change it without rebuilding.
COPY zenoh_router_config.json5 /rmw_zenoh_router/zenoh_router_config.json5
ENV ZENOH_ROUTER_CONFIG_URI=/rmw_zenoh_router/zenoh_router_config.json5

# For more detail, override at run time, e.g. -e RUST_LOG=zenoh=info,zenoh_transport=debug
ENV RUST_LOG=zenoh=info

# Zenoh router TCP listener and multicast scouting
EXPOSE 7447/tcp
EXPOSE 7446/udp

ENTRYPOINT [ "/zenoh_start.sh" ]
