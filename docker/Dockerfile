FROM ubuntu:22.04
ARG DEBIAN_FRONTEND=noninteractive
ARG UBUNTU_MIRROR=http://mirrors.tuna.tsinghua.edu.cn/ubuntu
RUN sed -i -E "s@http://(archive|security).ubuntu.com/ubuntu@$UBUNTU_MIRROR@g" /etc/apt/sources.list && \
    apt-get update && apt-get install -y --no-install-recommends \
      build-essential bc bison flex file gawk git ca-certificates openssh-client \
      cpio device-tree-compiler fakeroot kmod libelf-dev libssl-dev libmpc-dev \
      lib32stdc++6 lib32z1 lz4 lzop patch python3 python-is-python3 rsync \
      xxd xz-utils zlib1g-dev u-boot-tools unzip && \
    rm -rf /var/lib/apt/lists/*
RUN groupadd -g 1000 builder && useradd -m -u 1000 -g 1000 builder
USER builder
WORKDIR /work
CMD ["bash"]
