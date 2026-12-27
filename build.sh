#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

KERNEL_VERSION="4.9.337"
KERNEL_BUILD_DIR="${KERNEL_BUILD_DIR:-$PWD/linux-4.9.337}"
BUILD_DIR="${BUILD_DIR:-$PWD/.iso-build}"
[[ "$KERNEL_BUILD_DIR" = /* ]] || KERNEL_BUILD_DIR="$PWD/$KERNEL_BUILD_DIR"
[[ "$BUILD_DIR" = /* ]] || BUILD_DIR="$PWD/$BUILD_DIR"
ROOTFS="$BUILD_DIR/rootfs"
ISO_DIR="$BUILD_DIR/iso"
OUTPUT_DIR="$PWD/output"
ISO_IMAGE="$OUTPUT_DIR/minios7-e6400-amd64.iso"
DEBIAN_ARCHIVE="http://archive.debian.org/debian"
SECURITY_ARCHIVE="http://archive.debian.org/debian-security"

if [[ $EUID -ne 0 ]]; then
  echo "Ejecuta build.sh como root" >&2
  exit 1
fi
if [[ "$BUILD_DIR" = / || "$BUILD_DIR" = "$PWD" ]]; then
  echo "BUILD_DIR no es válido" >&2
  exit 1
fi
for command_name in debootstrap xorriso grub-mkrescue mksquashfs cpio depmod; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    echo "Falta el comando: $command_name" >&2
    exit 1
  fi
done
if [[ ! -f "$KERNEL_BUILD_DIR/arch/x86/boot/bzImage" || ! -f "$KERNEL_BUILD_DIR/.config" ]]; then
  echo "Compila primero el kernel con kernel-e6400.fragment" >&2
  exit 1
fi

rm -rf "$BUILD_DIR"
rm -f "$ISO_IMAGE"
mkdir -p "$ROOTFS" "$ISO_DIR/boot/grub" "$ISO_DIR/live" "$OUTPUT_DIR"

unmount_rootfs() {
  local target
  for target in dev/pts dev proc sys; do
    if mountpoint -q "$ROOTFS/$target"; then
      umount "$ROOTFS/$target"
    fi
  done
}
trap unmount_rootfs EXIT

debootstrap --arch=amd64 --variant=minbase --no-check-gpg buster "$ROOTFS" "$DEBIAN_ARCHIVE"

cat > "$ROOTFS/etc/apt/sources.list" <<EOF
deb [trusted=yes] $DEBIAN_ARCHIVE buster main contrib non-free
deb [trusted=yes] $SECURITY_ARCHIVE buster/updates main contrib non-free
EOF
cp /etc/resolv.conf "$ROOTFS/etc/resolv.conf"
mkdir -p "$ROOTFS/dev/pts" "$ROOTFS/proc" "$ROOTFS/sys"
mount --bind /dev "$ROOTFS/dev"
mount --bind /dev/pts "$ROOTFS/dev/pts"
mount -t proc proc "$ROOTFS/proc"
mount --bind /sys "$ROOTFS/sys"

chroot "$ROOTFS" dpkg --add-architecture i386
chroot "$ROOTFS" apt-get -o Acquire::Check-Valid-Until=false -o APT::Get::AllowUnauthenticated=true update
chroot "$ROOTFS" apt-get -y --no-install-recommends --allow-unauthenticated -o Acquire::Check-Valid-Until=false install sysvinit-core sysvinit-utils
chroot "$ROOTFS" apt-get -y --no-install-recommends --allow-unauthenticated \
  -o Acquire::Check-Valid-Until=false \
  install \
    live-boot live-boot-initramfs-tools live-config live-config-sysvinit \
    kmod udev dbus dbus-x11 \
    xserver-xorg-core xserver-xorg-video-intel \
    xserver-xorg-input-evdev xserver-xorg-input-synaptics \
    xinit x11-xserver-utils x11-utils xinput \
    xfce4-session xfce4-panel xfwm4 xfce4-settings xfdesktop4 \
    xfce4-terminal xfce4-appfinder xfce4-whiskermenu-plugin thunar \
    lightdm lightdm-gtk-greeter libpam-elogind \
    compton \
    wpasupplicant alsa-utils firmware-iwlwifi \
    wine wine64 wine32 gamemode cabextract ntfs-3g \
    libgl1-mesa-dri libgl1-mesa-glx \
    libgl1-mesa-dri:i386 libgl1-mesa-glx:i386 \
    zram-tools cpufrequtils \
    usbutils usb-modeswitch evtest \
    adwaita-icon-theme hicolor-icon-theme \
    gtk2-engines-murrine gtk2-engines-pixbuf \
    fonts-dejavu-core fontconfig mesa-utils \
    curl ca-certificates

if chroot "$ROOTFS" dpkg -s systemd >/dev/null 2>&1 || chroot "$ROOTFS" dpkg -s systemd-sysv >/dev/null 2>&1; then
  chroot "$ROOTFS" apt-get -y --allow-unauthenticated purge systemd systemd-sysv
fi
chroot "$ROOTFS" apt-get -y --no-install-recommends --allow-unauthenticated install sysvinit-core sysvinit-utils
chroot "$ROOTFS" sh -c 'if [ -x /lib/sysvinit/init ]; then ln -sf /lib/sysvinit/init /sbin/init; fi'
chroot "$ROOTFS" dpkg -s sysvinit-core xfce4-session lightdm wine gamemode >/dev/null

install -d "$ROOTFS/etc/sysctl.d" "$ROOTFS/etc/network" "$ROOTFS/etc/default"
printf '%s\n' minios7 > "$ROOTFS/etc/hostname"
cat > "$ROOTFS/etc/hosts" <<'EOF'
127.0.0.1 localhost
127.0.1.1 minios7
::1 localhost ip6-localhost ip6-loopback
EOF
cat > "$ROOTFS/etc/fstab" <<'EOF'
proc /proc proc defaults 0 0
sysfs /sys sysfs defaults 0 0
devpts /dev/pts devpts defaults 0 0
tmpfs /tmp tmpfs defaults,nosuid,nodev 0 0
tmpfs /dev/shm tmpfs defaults,nosuid,nodev 0 0
EOF
cat > "$ROOTFS/etc/network/interfaces" <<'EOF'
auto lo
iface lo inet loopback

allow-hotplug eth0
iface eth0 inet dhcp

allow-hotplug wlan0
iface wlan0 inet dhcp
EOF
cat > "$ROOTFS/etc/default/cpufrequtils" <<'EOF'
GOVERNOR="performance"
EOF
cat > "$ROOTFS/etc/default/zramswap" <<'EOF'
CORES=2
PERCENTAGE=60
PRIORITY=100
EOF
cat > "$ROOTFS/etc/sysctl.d/99-minios7.conf" <<'EOF'
vm.swappiness=10
vm.vfs_cache_pressure=50
kernel.printk=3 4 1 3
EOF
cat > "$ROOTFS/etc/default/grub" <<'EOF'
GRUB_DEFAULT=0
GRUB_TIMEOUT=5
GRUB_DISTRIBUTOR="MiniOS 7"
GRUB_CMDLINE_LINUX_DEFAULT="quiet splash acpi=noirq mitigations=off"
GRUB_CMDLINE_LINUX="acpi=noirq mitigations=off"
GRUB_GFXMODE=1024x768
GRUB_TERMINAL=console
EOF
cat > "$ROOTFS/etc/rc.local" <<'EOF'
#!/bin/sh
for governor in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    if [ -w "$governor" ]; then
        echo performance > "$governor"
    fi
done
modprobe zram num_devices=2
for device in /sys/block/zram*; do
    if [ -w "$device/comp_algorithm" ]; then
        echo lz4 > "$device/comp_algorithm"
    fi
done
/usr/sbin/zramswap start
exit 0
EOF
chmod 755 "$ROOTFS/etc/rc.local"
chroot "$ROOTFS" update-rc.d lightdm defaults
chroot "$ROOTFS" update-rc.d cpufrequtils defaults

install -d \
  "$ROOTFS/etc/skel/.config/autostart" \
  "$ROOTFS/etc/skel/.config/gtk-3.0" \
  "$ROOTFS/etc/skel/.config/xfce4/panel" \
  "$ROOTFS/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml" \
  "$ROOTFS/etc/X11/xorg.conf.d" \
  "$ROOTFS/etc/lightdm" \
  "$ROOTFS/usr/share/themes/Windows-7-Aero/xfwm4" \
  "$ROOTFS/usr/share/themes/Windows-7-Aero/gtk-2.0" \
  "$ROOTFS/usr/share/themes/Windows-7-Aero/gtk-3.0" \
  "$ROOTFS/usr/share/icons/Windows-7" \
  "$ROOTFS/var/lib/dbus"

cat > "$ROOTFS/etc/skel/.config/picom.conf" <<'EOF'
backend = "glx";
vsync = true;
unredir-if-possible = true;
unredir-if-possible-delay = 0;
shadow = true;
shadow-opacity = 0.45;
fade = true;
fade-delay = 0;
fade-step = 0.03;
opacity-rule = [ "95:class_g = 'Firefox'" ];
EOF
cp "$ROOTFS/etc/skel/.config/picom.conf" "$ROOTFS/etc/skel/.config/compton.conf"
cat > "$ROOTFS/etc/skel/.config/autostart/picom.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Picom Aero
Exec=compton
X-GNOME-Autostart-enabled=true
EOF
cat > "$ROOTFS/etc/skel/.config/gtk-3.0/gtk.css" <<'EOF'
* {
  -gtk-icon-style: symbolic;
}
.window-frame,
.window-frame:backdrop {
  background: linear-gradient(to bottom, #f4f9ff 0%, #d9ecff 48%, #b9d8f2 52%, #e8f4ff 100%);
  border: 1px solid #8fb3cc;
  border-radius: 6px;
  box-shadow: 0 0 18px rgba(120, 190, 255, 0.55);
}
#whisker-menu,
whisker-menu,
.whisker-menu {
  background: linear-gradient(to bottom, #f7fbff, #dceeff);
  color: #102a43;
  border: 1px solid #8fb3cc;
}
.header-bar,
.header-bar .button,
button,
.button {
  background: linear-gradient(to bottom, #ffffff, #dceeff);
  color: #102a43;
  border: 1px solid #9fbad0;
  border-radius: 4px;
}
EOF
cp "$ROOTFS/etc/skel/.config/gtk-3.0/gtk.css" "$ROOTFS/usr/share/themes/Windows-7-Aero/gtk-3.0/gtk.css"
mkdir -p "$ROOTFS/etc/gtk-3.0"
cp "$ROOTFS/etc/skel/.config/gtk-3.0/gtk.css" "$ROOTFS/etc/gtk-3.0/gtk.css"
cat > "$ROOTFS/usr/share/themes/Windows-7-Aero/gtk-2.0/gtkrc" <<'EOF'
style "aero" {
  bg[NORMAL] = { 232, 242, 253 }
  bg[PRELIGHT] = { 245, 250, 255 }
  bg[ACTIVE] = { 185, 216, 242 }
  bg[SELECTED] = { 0, 120, 215 }
  fg[NORMAL] = { 16, 42, 67 }
  text[NORMAL] = { 16, 42, 67 }
  base[NORMAL] = { 255, 255, 255 }
  base[SELECTED] = { 0, 120, 215 }
  engine "murrine" {
    gradient_direction = 1
    highlight_shade = 1.2
    shade_type = "normal"
  }
}
widget_class "*" style "aero"
EOF
if [[ -d "$ROOTFS/usr/share/themes/Clearlooks/xfwm4" ]]; then
  cp -a "$ROOTFS/usr/share/themes/Clearlooks/xfwm4/." "$ROOTFS/usr/share/themes/Windows-7-Aero/xfwm4/"
fi
if [[ -d "$ROOTFS/usr/share/themes/Clearlooks/gtk-2.0" ]]; then
  cp -a "$ROOTFS/usr/share/themes/Clearlooks/gtk-2.0/." "$ROOTFS/usr/share/themes/Windows-7-Aero/gtk-2.0/"
fi
cat > "$ROOTFS/usr/share/themes/Windows-7-Aero/xfwm4/themerc" <<'EOF'
active_title_bg_color = #dceeff
active_title_text_color = #102a43
inactive_title_bg_color = #edf3f8
inactive_title_text_color = #627d98
active_border_color = #9fbad0
inactive_border_color = #c7d5e0
button_offset = 0
title_vertical_offset = 0
title_horizontal_offset = 0
button_layout = HMCR
frame_geometry = 4
menu_font = DejaVu Sans 8
active_title_font = DejaVu Sans Bold 9
inactive_title_font = DejaVu Sans 9
EOF
cat > "$ROOTFS/usr/share/themes/Windows-7-Aero/index.theme" <<'EOF'
[Desktop Entry]
Type=X-GNOME-Metatheme
Name=Windows-7-Aero
Comment=Aero Glass inspired XFCE theme

[Xfwm4]
MetaData/Version=1.0
EOF
cat > "$ROOTFS/usr/share/icons/Windows-7/index.theme" <<'EOF'
[Icon Theme]
Name=Windows-7
Comment=Windows 7 inspired icon theme
Inherits=Adwaita,hicolor
EOF
curl -fL --retry 3 https://github.com/B00merang-Project/Windows-7/archive/HEAD.tar.gz | tar -xz --strip-components=1 -C "$ROOTFS/usr/share/themes/Windows-7-Aero"
curl -fL --retry 3 https://github.com/B00merang-Artwork/Windows-7/archive/HEAD.tar.gz | tar -xz --strip-components=1 -C "$ROOTFS/usr/share/icons/Windows-7"
cat > "$ROOTFS/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xsettings.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xsettings" version="1.0">
  <property name="Net" type="empty">
    <property name="ThemeName" type="string" value="Windows-7-Aero"/>
    <property name="IconThemeName" type="string" value="Windows-7"/>
    <property name="CursorThemeName" type="string" value="Adwaita"/>
    <property name="DoubleClickTime" type="int" value="400"/>
  </property>
  <property name="Xft" type="empty">
    <property name="DPI" type="int" value="96"/>
    <property name="Antialias" type="int" value="1"/>
    <property name="Hinting" type="int" value="1"/>
    <property name="HintStyle" type="string" value="hintfull"/>
    <property name="RGBA" type="string" value="rgb"/>
  </property>
</channel>
EOF
cat > "$ROOTFS/etc/skel/.config/xfce4/xfconf/xfce-perchannel-xml/xfwm4.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfwm4" version="1.0">
  <property name="general" type="empty">
    <property name="theme" type="string" value="Windows-7-Aero"/>
    <property name="active_alpha" type="int" value="235"/>
    <property name="inactive_alpha" type="int" value="190"/>
    <property name="button_layout" type="string" value="HMCR"/>
    <property name="title_vertical_offset" type="int" value="0"/>
    <property name="title_horizontal_offset" type="int" value="0"/>
  </property>
</channel>
EOF
cat > "$ROOTFS/etc/skel/.config/xfce4/panel/default.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<channel name="xfce4-panel" version="1.0">
  <property name="config_version" type="int" value="2"/>
  <property name="panels" type="array">
    <property name="panel-1" type="string" value="panel-1"/>
  </property>
  <property name="panel-1" type="empty">
    <property name="name" type="string" value="Superbar"/>
    <property name="position" type="array">
      <property name="x" type="int" value="0"/>
      <property name="y" type="int" value="0"/>
      <property name="length" type="uint" value="100"/>
      <property name="position" type="uint" value="6"/>
    </property>
    <property name="length" type="uint" value="100"/>
    <property name="position" type="uint" value="6"/>
    <property name="size" type="uint" value="36"/>
    <property name="plugin-ids" type="array">
      <property name="plugin-1" type="string" value="whiskermenu"/>
      <property name="plugin-2" type="string" value="separator"/>
      <property name="plugin-3" type="string" value="systray"/>
    </property>
  </property>
  <property name="plugins" type="array">
    <property name="plugin-1" type="string" value="whiskermenu"/>
    <property name="plugin-2" type="string" value="separator"/>
    <property name="plugin-3" type="string" value="systray"/>
  </property>
  <property name="plugin-1" type="empty">
    <property name="title" type="bool" value="true"/>
  </property>
  <property name="plugin-2" type="empty">
    <property name="style" type="uint" value="0"/>
    <property name="expand" type="bool" value="true"/>
  </property>
  <property name="plugin-3" type="empty"/>
</channel>
EOF
cat > "$ROOTFS/etc/lightdm/lightdm.conf" <<'EOF'
[LightDM]
start-default-seat=true

[Seat:*]
greeter-session=lightdm-gtk-greeter
user-session=xfce
autologin-user=mini
autologin-user-timeout=0
session-wrapper=/etc/X11/Xsession
EOF
cat > "$ROOTFS/etc/X11/xorg.conf" <<'EOF'
Section "ServerLayout"
    Identifier "Layout0"
    Screen "Screen0"
EndSection
Section "Device"
    Identifier "Intel GMA 4500MHD"
    Driver "intel"
    Option "AccelMethod" "sna"
    Option "DRI" "2"
    Option "TearFree" "true"
EndSection
Section "Monitor"
    Identifier "Monitor0"
EndSection
Section "Screen"
    Identifier "Screen0"
    Device "Intel GMA 4500MHD"
    Monitor "Monitor0"
    DefaultDepth 24
    SubSection "Display"
        Depth 24
        Modes "1280x800" "1024x768"
    EndSubSection
EndSection
EOF
cat > "$ROOTFS/etc/X11/xorg.conf.uxa" <<'EOF'
Section "ServerLayout"
    Identifier "Layout0"
    Screen "Screen0"
EndSection
Section "Device"
    Identifier "Intel GMA 4500MHD UXA"
    Driver "intel"
    Option "AccelMethod" "uxa"
    Option "DRI" "2"
EndSection
Section "Monitor"
    Identifier "Monitor0"
EndSection
Section "Screen"
    Identifier "Screen0"
    Device "Intel GMA 4500MHD UXA"
    Monitor "Monitor0"
    DefaultDepth 24
    SubSection "Display"
        Depth 24
        Modes "1280x800" "1024x768"
    EndSubSection
EndSection
EOF
chroot "$ROOTFS" useradd -m -s /bin/bash mini
chroot "$ROOTFS" passwd -d mini
chroot "$ROOTFS" sh -c 'for group in audio video input plugdev; do if getent group "$group" >/dev/null 2>&1; then usermod -aG "$group" mini; fi; done'
cp -a "$ROOTFS/etc/skel/." "$ROOTFS/home/mini/"
chroot "$ROOTFS" chown -R mini:mini /home/mini

make -C "$KERNEL_BUILD_DIR" modules_install INSTALL_MOD_PATH="$ROOTFS"
depmod -b "$ROOTFS" "$KERNEL_VERSION"
install -m 0644 "$KERNEL_BUILD_DIR/arch/x86/boot/bzImage" "$ROOTFS/boot/vmlinuz-$KERNEL_VERSION"
install -m 0644 "$KERNEL_BUILD_DIR/System.map" "$ROOTFS/boot/System.map-$KERNEL_VERSION"
install -m 0644 "$KERNEL_BUILD_DIR/.config" "$ROOTFS/boot/config-$KERNEL_VERSION"
chroot "$ROOTFS" update-initramfs -c -k "$KERNEL_VERSION"
install -m 0644 "$ROOTFS/boot/vmlinuz-$KERNEL_VERSION" "$ISO_DIR/boot/vmlinuz-$KERNEL_VERSION"
install -m 0644 "$ROOTFS/boot/initrd.img-$KERNEL_VERSION" "$ISO_DIR/boot/initrd.img-$KERNEL_VERSION"

cat > "$ISO_DIR/boot/grub/grub.cfg" <<'EOF'
set default=0
set timeout=5
insmod gfxterm
insmod vbe
insmod videoinfo
terminal_output gfxterm

menuentry "MiniOS 7 - Windows 7 Gaming E6400" {
    linux /boot/vmlinuz-4.9.337 boot=live components noswap quiet splash acpi=noirq mitigations=off
    initrd /boot/initrd.img-4.9.337
}

menuentry "MiniOS 7 - Safe graphics" {
    linux /boot/vmlinuz-4.9.337 boot=live components noswap acpi=noirq mitigations=off xforcevesa
    initrd /boot/initrd.img-4.9.337
}
EOF

chroot "$ROOTFS" apt-get clean
tr -d '-' < /proc/sys/kernel/random/uuid > "$ROOTFS/etc/machine-id"
ln -sf /etc/machine-id "$ROOTFS/var/lib/dbus/machine-id"
rm -rf "$ROOTFS/var/log/"* "$ROOTFS/tmp/"* "$ROOTFS/var/tmp/"*
rm -f "$ROOTFS/var/cache/apt/archives/"*.deb
unmount_rootfs
trap - EXIT

mksquashfs "$ROOTFS" "$ISO_DIR/live/filesystem.squashfs" \
  -comp lz4 -b 1M -noappend -no-xattrs -wildcards \
  -e 'dev/*' 'proc/*' 'sys/*'
grub-mkrescue -o "$ISO_IMAGE" "$ISO_DIR"
xorriso -indev "$ISO_IMAGE" -toc >/dev/null 2>&1
ls -lh "$ISO_IMAGE"
