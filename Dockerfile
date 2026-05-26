# Multi-arch Dockerfile for spark_fast_lio (FAST-LIO2 fork).
# Targets: linux/amd64 (dev host) and linux/arm64 (NVIDIA DGX Spark).
# Goal: identical library versions and build flags on both archs so that any
# remaining numerical difference is from the architecture itself, not from
# library/version skew.

FROM ros:jazzy-ros-base

ENV DEBIAN_FRONTEND=noninteractive
ENV ROS_DISTRO=jazzy

# Build tooling and runtime visualization (rviz2) not present in ros-base
RUN apt-get update && apt-get install -y --no-install-recommends \
      build-essential \
      cmake \
      git \
      python3-colcon-common-extensions \
      python3-rosdep \
      ros-${ROS_DISTRO}-rviz2 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /ros2_ws
RUN mkdir -p src/spark-fast-lio/spark_fast_lio

# Copy package.xml first so the rosdep layer caches when only sources change.
COPY spark_fast_lio/package.xml /ros2_ws/src/spark-fast-lio/spark_fast_lio/package.xml

# Install ROS deps declared in package.xml (PCL, tf2, etc.).
# rosdep is already initialized in ros:jazzy-ros-base; just update + install.
# `rosdep update` fetches yaml from raw.githubusercontent.com and times out
# intermittently — retry up to 5x.
RUN apt-get update \
    && for i in 1 2 3 4 5; do \
         rosdep update --rosdistro=${ROS_DISTRO} && break || \
         { echo "rosdep update failed (attempt $i/5), retrying in 10s..."; sleep 10; }; \
       done \
    && rosdep install --from-paths src --ignore-src -r -y \
    && rm -rf /var/lib/apt/lists/*

# Now copy full source (third_party submodules must be present in the build
# context — ensure `git submodule update --init --recursive` was run).
COPY . /ros2_ws/src/spark-fast-lio/

# .dockerignore excludes the PCD/ dir on host (24 GB of saved scans) so an
# empty placeholder doesn't survive the COPY. The source path is baked into
# the binary via the ROOT_DIR macro in CMakeLists.txt — recreate it here so
# pcd_save_en works out of the box. Mount a host dir on top of this path to
# persist PCDs across `--rm` runs.
RUN mkdir -p /ros2_ws/src/spark-fast-lio/spark_fast_lio/PCD

# Build. Cross-arch numerical flags (-O2, -fno-fast-math, -ffp-contract=off,
# EIGEN_DONT_VECTORIZE, EIGEN_DISABLE_UNALIGNED_ARRAY_ASSERT, MP_PROC_NUM=1)
# are baked into spark_fast_lio/CMakeLists.txt — do not duplicate via
# --cmake-args, since the in-tree set() calls would override anyway.
RUN . /opt/ros/${ROS_DISTRO}/setup.sh \
    && colcon build \
        --packages-select spark_fast_lio \
        --cmake-args -DCMAKE_BUILD_TYPE=Release

# Auto-source for interactive shells
RUN echo "source /opt/ros/${ROS_DISTRO}/setup.bash" >> /root/.bashrc \
    && echo "source /ros2_ws/install/setup.bash" >> /root/.bashrc

# Entrypoint: source ROS + workspace, then exec the user command.
RUN cat > /ros_entrypoint.sh <<'EOF'
#!/bin/bash
set -e
source "/opt/ros/${ROS_DISTRO}/setup.bash"
source "/ros2_ws/install/setup.bash"
exec "$@"
EOF
RUN chmod +x /ros_entrypoint.sh

ENTRYPOINT ["/ros_entrypoint.sh"]
CMD ["bash"]
