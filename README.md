# RMW-Zenoh router docker (built from source)

This is a docker for a ROS2 Zenoh router. Unlike [rmw_zenoh_router_docker](https://github.com/xopxe/rmw_zenoh_router_docker), which installs the router using `apt`, this one builds [rmw_zenoh](https://github.com/ros2/rmw_zenoh) (including the vendored zenoh-c and zenoh-cpp) from sources. That allows running a newer version than the released one, a specific commit or fork, or enabling extra zenoh features.

The build is multi-stage: rmw_zenoh is compiled in a `ros-base` image, and the result is copied into a slim Ubuntu image that only contains its runtime dependencies.

## Build

From this project directory call:

```sh
docker image build -t rmw_zenoh_router_src:jazzy $PWD
```

The zenoh-c (Rust) compilation takes a while and uses all cores. It needs some RAM too, so building on a small board can be slow or fail.

The following build arguments can be set with `--build-arg NAME=value`:

| Argument | Default | Description |
| --- | --- | --- |
| `ROS_DISTRO` | `jazzy` | ROS 2 distribution. |
| `UBUNTU` | `noble` | Ubuntu release matching `ROS_DISTRO` (e.g. jazzy: noble, humble: jammy). |
| `RMW_ZENOH_REPO` | `https://github.com/ros2/rmw_zenoh.git` | Repository to build from. |
| `RMW_ZENOH_VERSION` | `${ROS_DISTRO}` | Branch, tag or commit to build. |
| `ZENOHC_EXTRA_FEATURES` | (empty) | Additional zenoh-c cargo features, space separated (e.g. `stats`). zenoh features that zenoh-c does not expose can be given as `zenoh/<feature>`. Not supported by release `0.2.13` and older: the build fails if the selected version does not support it. |

For example, to build a specific release:

```sh
docker image build -t rmw_zenoh_router_src:jazzy \
  --build-arg RMW_ZENOH_VERSION=0.2.13 \
  $PWD
```

Or to build the tip of the `jazzy` branch with the `stats` feature:

```sh
docker image build -t rmw_zenoh_router_src:jazzy \
  --build-arg ZENOHC_EXTRA_FEATURES=stats \
  $PWD
```

Docker caches the clone step, so to pick up new commits on a branch add `--no-cache`.

`zenoh_router_config.json5` is the default router configuration of the `jazzy` branch. If you build another version, you may want to replace it with that version's `rmw_zenoh_cpp/config/DEFAULT_RMW_ZENOH_ROUTER_CONFIG.json5`.

The configuration is copied into the image, so the image runs without any mount. The examples below also mount the file read-only over the built-in copy, so edits take effect on the next restart without rebuilding.

## Start manually

```sh
docker run --init --rm \
  --network=host \
  -v $PWD/zenoh_router_config.json5:/rmw_zenoh_router/zenoh_router_config.json5:ro \
  rmw_zenoh_router_src:jazzy
```

The router logs at `info` level by default. For transport debug output add `-e RUST_LOG=zenoh=info,zenoh_transport=debug` to the `docker run` line.

## Install as `systemd` service

Edit `rmw_zenoh_router_src.service` file, set the path to this directory's `zenoh_router_config.json5` in the ExecStart line (just after the `-v`). Then:

```sh
sudo cp -v rmw_zenoh_router_src.service /etc/systemd/system/
sudo systemctl enable rmw_zenoh_router_src.service
sudo systemctl start rmw_zenoh_router_src.service
```

Only one router can listen on the host's port 7447. The service declares `Conflicts=rmw_zenoh_router.service`, so starting it stops the `apt` based router, and the other way round. Still, do not enable both: only one of them would start at boot.

Verify it is working:

```sh
sudo systemctl status rmw_zenoh_router_src.service
sudo journalctl -f -u rmw_zenoh_router_src.service
```

To uninstall:

```sh
sudo systemctl stop rmw_zenoh_router_src.service
sudo systemctl disable rmw_zenoh_router_src.service
sudo rm /etc/systemd/system/rmw_zenoh_router_src.service
sudo systemctl daemon-reload
```

## Who

Jorge, <jvisca@fing.edu.uy>
