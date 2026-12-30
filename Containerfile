FROM archlinux:latest

RUN cat > /etc/pacman.conf <<'PACCONF'
[options]
HoldPkg = pacman glibc
Architecture = auto
ParallelDownloads = 1
XferCommand = /usr/bin/curl -L --connect-timeout 20 --retry 5 --retry-delay 3 -C - -f -o %o %u
SigLevel    = Required DatabaseOptional
LocalFileSigLevel = Optional

[core]
Server = https://mirror.yandex.ru/archlinux/$repo/os/$arch
Server = https://mirror.truenetwork.ru/archlinux/$repo/os/$arch
Server = https://repository.su/archlinux/$repo/os/$arch

[extra]
Server = https://mirror.yandex.ru/archlinux/$repo/os/$arch
Server = https://mirror.truenetwork.ru/archlinux/$repo/os/$arch
Server = https://repository.su/archlinux/$repo/os/$arch
PACCONF

RUN pacman -Syu --noconfirm --overwrite '*' \
    gcc make patch binutils pkgconf xxhash pahole libelf libdrm bc perl python cpio kmod \
    git wget curl unzip tar zstd xz gzip sed gawk coreutils which \
  && pacman -Scc --noconfirm

RUN curl -fL --retry 5 -o /tmp/headers.pkg.tar.zst \
    https://steamdeck-packages.steamos.cloud/archlinux-mirror/jupiter-3.9/os/x86_64/linux-neptune-72-headers-7.2.15.valve.stable3.9.3-1-x86_64.pkg.tar.zst \
 && tar -I zstd -xf /tmp/headers.pkg.tar.zst -C / \
 && rm /tmp/headers.pkg.tar.zst \
 && HDR=$(find /usr/lib/modules -maxdepth 1 -mindepth 1 -type d | head -1) \
 && KVER=$(uname -r) \
 && mkdir -p /lib/modules/"$KVER" \
 && ln -sfn "$HDR" /lib/modules/"$KVER"/build \
 && sed -i "s|^#define UTS_RELEASE.*|#define UTS_RELEASE \"$KVER\"|" "$HDR/build/include/generated/utsrelease.h" \
 && echo "KVER=$KVER HDR=$HDR"

RUN git clone --depth 1 https://github.com/DisplayLink/evdi.git /src/evdi \
 && cd /src/evdi/module \
 && make KVER=$(uname -r) CONFIG_GCC_PLUGINS= -j$(nproc) \
 && ls -la /src/evdi/module/evdi.ko
