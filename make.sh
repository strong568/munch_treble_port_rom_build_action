#!/bin/bash

URL="$1"              # Port ROM download URL
VENDOR_URL="$2"       # Base (Vendor) ROM download URL
GITHUB_ENV="$3"       # Output environment variables file
GITHUB_WORKSPACE="$4" # Working directory

Red='\033[1;31m'    # Bold Red
Yellow='\033[1;33m' # Bold Yellow
Blue='\033[1;34m'   # Bold Blue
Green='\033[1;32m'  # Bold Green

device=munch # Device codename

port_os_version=$(echo ${URL} | cut -d"/" -f4)                   # Port ROM OS version
port_zip_name=$(echo ${URL} | cut -d"/" -f5)                     # Port ROM zip filename
vendor_os_version=$(echo ${VENDOR_URL} | cut -d"/" -f4)          # Base ROM OS version
vendor_zip_name=$(echo ${VENDOR_URL} | cut -d"/" -f5)            # Base ROM zip filename
android_version=$(echo ${URL} | cut -d"." -f12 | cut -d"-" -f3) # Android version
build_time=$(date) && build_utc=$(date -d "$build_time" +%s)   # Build timestamp

# Tool paths
magiskboot="$GITHUB_WORKSPACE"/tools/magiskboot
a7z="$GITHUB_WORKSPACE"/tools/7zzs
payload_extract="$GITHUB_WORKSPACE"/tools/payload_extract
erofs_extract="$GITHUB_WORKSPACE"/tools/extract.erofs
erofs_mkfs="$GITHUB_WORKSPACE"/tools/mkfs.erofs
lpmake="$GITHUB_WORKSPACE"/tools/lpmake

sudo chmod -R 777 "$GITHUB_WORKSPACE"/tools

Start_Time() {
  Start_s=$(date +%s)
  Start_ns=$(date +%N)
}

End_Time() {
  local End_s End_ns time_s time_ns
  End_s=$(date +%s)
  End_ns=$(date +%N)
  time_s=$((10#$End_s - 10#$Start_s))
  time_ns=$((10#$End_ns - 10#$Start_ns))
  if ((time_ns < 0)); then
    ((time_s--))
    ((time_ns += 1000000000))
  fi
 
  local ns ms sec min hour
  ns=$((time_ns % 1000000))
  ms=$((time_ns / 1000000))
  sec=$((time_s % 60))
  min=$((time_s / 60 % 60))
  hour=$((time_s / 3600))

  if ((hour > 0)); then
    echo -e "${Green}- $1 took: ${Blue}${hour}h ${min}m ${sec}s ${ms}ms"
  elif ((min > 0)); then
    echo -e "${Green}- $1 took: ${Blue}${min}m ${sec}s ${ms}ms"
  elif ((sec > 0)); then
    echo -e "${Green}- $1 took: ${Blue}${sec}s ${ms}ms"
  elif ((ms > 0)); then
    echo -e "${Green}- $1 took: ${Blue}${ms}ms"
  else
    echo -e "${Green}- $1 took: ${Blue}${ns}ns"
  fi
}

### Download ROM Packages
echo -e "${Red}- Starting ROM package downloads"
Start_Time
echo -e "${Yellow}- Downloading Base ROM"
aria2c -x16 -s16 -j$(nproc) -U "Mozilla/5.0" -d "$GITHUB_WORKSPACE" ${VENDOR_URL}
End_Time "Base ROM download"
echo -e "${Yellow}- Downloading Port ROM"
Start_Time
aria2c -x16 -s16 -j$(nproc) -U "Mozilla/5.0" -d "$GITHUB_WORKSPACE" ${URL}
End_Time "Port ROM download"
### ROM Package Downloads Complete

### Unpack ROMs
echo -e "${Red}- Starting ROM extraction"
mkdir -p "$GITHUB_WORKSPACE"/"${device}"
mkdir -p "$GITHUB_WORKSPACE"/images/config
mkdir -p "$GITHUB_WORKSPACE"/zip

echo -e "${Yellow}- Extracting Base ROM"
Start_Time
$a7z x "$GITHUB_WORKSPACE"/${vendor_zip_name} -o"$GITHUB_WORKSPACE"/"${device}" payload.bin >/dev/null
rm -rf "$GITHUB_WORKSPACE"/${vendor_zip_name}
End_Time "Base ROM extraction"

mkdir -p "$GITHUB_WORKSPACE"/Extra_dir
echo -e "${Red}- Extracting Base ROM Payload"
$payload_extract -s -o "$GITHUB_WORKSPACE"/Extra_dir/ -i "$GITHUB_WORKSPACE"/"${device}"/payload.bin -X mi_ext,system,product -e -T0
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"/payload.bin

echo -e "${Yellow}- Extracting Port ROM"
Start_Time
$a7z x "$GITHUB_WORKSPACE"/${port_zip_name} -o"$GITHUB_WORKSPACE"/images payload.bin >/dev/null
rm -rf "$GITHUB_WORKSPACE"/${port_zip_name}
End_Time "Port ROM extraction"

echo -e "${Red}- Unpacking Base ROM Images"
for i in system_ext odm vendor; do
  echo -e "${Yellow}- Unpacking Base ROM image: $i.img"
  cd "$GITHUB_WORKSPACE"/"${device}"
  sudo $erofs_extract -i "$GITHUB_WORKSPACE"/Extra_dir/$i.img -x -s
  rm -rf "$GITHUB_WORKSPACE"/Extra_dir/$i.img
done

sudo mkdir -p "$GITHUB_WORKSPACE"/"${device}"/firmware-update/
sudo cp -rf "$GITHUB_WORKSPACE"/Extra_dir/* "$GITHUB_WORKSPACE"/"${device}"/firmware-update/

cd "$GITHUB_WORKSPACE"/images
echo -e "${Red}- Extracting Port ROM Payload"
$payload_extract -s -o "$GITHUB_WORKSPACE"/images/ -i "$GITHUB_WORKSPACE"/images/payload.bin -X mi_ext,product,system,system_ext,odm -T0
sudo rm -rf "$GITHUB_WORKSPACE"/images/payload.bin

echo -e "${Red}- Unpacking Port ROM Images"
for i in mi_ext product system system_ext odm; do
  echo -e "${Yellow}- Unpacking Port ROM image: $i"
  sudo $erofs_extract -i "$GITHUB_WORKSPACE"/images/$i.img -x -s
  rm -rf "$GITHUB_WORKSPACE"/images/$i.img
done
### Unpacking Complete

### Write Environment Variables
echo -e "${Red}- Writing environment variables"

echo "build_time=$build_time" >> "$GITHUB_ENV"
echo -e "${Blue}- Build Date: $build_time"

odm_build_prop="$GITHUB_WORKSPACE/images/odm/etc/build.prop"
model=$(grep '^ro.product.odm.marketname=' "$odm_build_prop" | head -n1 | cut -d'=' -f2-)

{
  echo "model<<EOF"
  echo "$model"
  echo "EOF"
} >> "$GITHUB_ENV"

echo -e "${Blue}- Port Device Model: $model"

echo "port_os_version=$port_os_version" >> "$GITHUB_ENV"
echo -e "${Blue}- Port ROM Version: $port_os_version"

echo "vendor_os_version=$vendor_os_version" >> "$GITHUB_ENV"

system_build_prop=$(find "$GITHUB_WORKSPACE/images/system/system/" -maxdepth 1 -type f -name "build.prop" | head -n 1)

port_security_patch=$(grep '^ro.build.version.security_patch=' "$system_build_prop" | cut -d'=' -f2-)
echo -e "${Blue}- Port Security Patch: $port_security_patch"
echo "port_security_patch=$port_security_patch" >> "$GITHUB_ENV"

vendor_build_prop="$GITHUB_WORKSPACE/${device}/vendor/build.prop"
vendor_security_patch=$(grep '^ro.vendor.build.security_patch=' "$vendor_build_prop" | cut -d'=' -f2-)
echo -e "${Blue}- Base Security Patch: $vendor_security_patch"
echo "vendor_security_patch=$vendor_security_patch" >> "$GITHUB_ENV"

port_base_line=$(grep '^ro.system.build.id=' "$system_build_prop" | cut -d'=' -f2-)
echo -e "${Blue}- Port Baseline Version: $port_base_line"
echo "port_base_line=$port_base_line" >> "$GITHUB_ENV"

system_ext_build_prop="$GITHUB_WORKSPACE/${device}/system_ext/etc/build.prop"
origin_base_line=$(grep '^ro.system_ext.build.id=' "$system_ext_build_prop" | cut -d'=' -f2-)
echo -e "${Blue}- Base Baseline Version: $origin_base_line"
echo "origin_base_line=$origin_base_line" >> "$GITHUB_ENV"

vendor_base_line=$(grep '^ro.vendor.build.id=' "$vendor_build_prop" | cut -d'=' -f2-)
echo -e "${Blue}- Base Vendor Baseline Version: $vendor_base_line"
echo "vendor_base_line=$vendor_base_line" >> "$GITHUB_ENV"

### Feature & Bug Fixes
echo -e "${Red}- Starting feature and bug fixes"
Start_Time

# Disable AVB 2.0 verification
echo -e "${Red}- Disabling AVB 2.0 verification"
"$GITHUB_WORKSPACE"/tools/vbmeta-disable-verification "$GITHUB_WORKSPACE"/"${device}"/firmware-update/vbmeta.img
"$GITHUB_WORKSPACE"/tools/vbmeta-disable-verification "$GITHUB_WORKSPACE"/"${device}"/firmware-update/vbmeta_system.img

# Replace fstab (EROFS version)
mv -f "$GITHUB_WORKSPACE"/"${device}"_files/fstab.qcom.erofs "$GITHUB_WORKSPACE"/"${device}"_files/fstab.qcom

# Remove mi_ext and pangu entries from fstab
echo -e "${Yellow}- Removing mi_ext and overlay entries from fstab"
sudo sed -i "/mi_ext/d" "$GITHUB_WORKSPACE"/"${device}"_files/fstab.qcom
sudo sed -i "/overlay/d" "$GITHUB_WORKSPACE"/"${device}"_files/fstab.qcom

# Replace Vendor fstab
sudo cp -f "$GITHUB_WORKSPACE"/"${device}"_files/fstab.qcom "$GITHUB_WORKSPACE"/"${device}"/vendor/etc/fstab.qcom

# Process AnyKernel3 kernel package
echo -e "${Red}- Extracting AnyKernel3 kernel package"
mkdir -p "$GITHUB_WORKSPACE/kernel"
unzip -o "$GITHUB_WORKSPACE/"${device}"_files/"${device}"_kernel.zip" -d "$GITHUB_WORKSPACE/kernel"

# Unpack boot.img
echo -e "${Red}- Unpacking boot.img"
mkdir -p "$GITHUB_WORKSPACE/boot_unpack"
cd "$GITHUB_WORKSPACE/boot_unpack"
"$magiskboot" unpack "$GITHUB_WORKSPACE/${device}/firmware-update/boot.img"

# Unpack vendor_boot.img
echo -e "${Red}- Unpacking vendor_boot.img"
mkdir -p "$GITHUB_WORKSPACE/vendor_boot_unpack"
cd "$GITHUB_WORKSPACE/vendor_boot_unpack"
"$magiskboot" unpack "$GITHUB_WORKSPACE/${device}/firmware-update/vendor_boot.img"

# Replace kernel Image
echo -e "${Red}- Replacing kernel"
cd "$GITHUB_WORKSPACE/boot_unpack"
[ -f "$GITHUB_WORKSPACE/kernel/Image" ] && cp -f "$GITHUB_WORKSPACE/kernel/Image" kernel

# Replace dtb
echo -e "${Red}- Replacing dtb"
cd "$GITHUB_WORKSPACE/vendor_boot_unpack"
[ -f "$GITHUB_WORKSPACE/kernel/dtb" ] && cp -f "$GITHUB_WORKSPACE/kernel/dtb" dtb

# Repack boot.img
echo -e "${Red}- Repacking boot.img"
cd "$GITHUB_WORKSPACE/boot_unpack"
"$magiskboot" repack "$GITHUB_WORKSPACE/${device}/firmware-update/boot.img"
mv -f new-boot.img "$GITHUB_WORKSPACE/${device}/firmware-update/boot.img"

# Repack vendor_boot.img
echo -e "${Red}- Repacking vendor_boot.img"
cd "$GITHUB_WORKSPACE/vendor_boot_unpack"
"$magiskboot" repack "$GITHUB_WORKSPACE/${device}/firmware-update/vendor_boot.img"
mv -f new-boot.img "$GITHUB_WORKSPACE/${device}/firmware-update/vendor_boot.img"

# Replace dtbo.img
echo -e "${Red}- Replacing dtbo.img"
[ -f "$GITHUB_WORKSPACE/kernel/dtbo.img" ] && cp -f "$GITHUB_WORKSPACE/kernel/dtbo.img" "$GITHUB_WORKSPACE/${device}/firmware-update/dtbo.img"

# Embed Custom Recovery
echo -e "${Red}- Embedding Recovery"
if [ -f "$GITHUB_WORKSPACE"/"${device}"_files/"${device}"_recovery.zip ]; then
  echo -e "${Yellow}- Extracting Recovery image"
  mkdir -p "$GITHUB_WORKSPACE"/recovery_temp
  unzip -o "$GITHUB_WORKSPACE"/"${device}"_files/"${device}"_recovery.zip -d "$GITHUB_WORKSPACE"/recovery_temp
  
  if [ -f "$GITHUB_WORKSPACE"/recovery_temp/recovery.img ]; then
    echo -e "${Yellow}- Unpacking Recovery image to extract ramdisk.cpio"
    cd "$GITHUB_WORKSPACE"/recovery_temp
    "$magiskboot" unpack recovery.img
    cp -f "$GITHUB_WORKSPACE"/recovery_temp/ramdisk.cpio "$GITHUB_WORKSPACE"/tools/ramdisk.cpio
    cd "$GITHUB_WORKSPACE"
    
    mkdir -p "$GITHUB_WORKSPACE"/rec_boot
    cp -f "$GITHUB_WORKSPACE/${device}/firmware-update/boot.img" "$GITHUB_WORKSPACE"/rec_boot/
    cp -f "$magiskboot" "$GITHUB_WORKSPACE"/rec_boot/
    chmod +x "$GITHUB_WORKSPACE"/rec_boot/magiskboot
    cd "$GITHUB_WORKSPACE"/rec_boot || exit
    ./magiskboot unpack boot.img
    cp -f "$GITHUB_WORKSPACE"/tools/ramdisk.cpio ./ramdisk.cpio
    ./magiskboot repack boot.img boot_rec.img
    cd "$GITHUB_WORKSPACE" || exit
    cp -f "$GITHUB_WORKSPACE"/rec_boot/boot_rec.img "$GITHUB_WORKSPACE/${device}/firmware-update/boot.img"
    rm -rf "$GITHUB_WORKSPACE"/rec_boot
    rm -rf "$GITHUB_WORKSPACE"/recovery_temp
    rm -f "$GITHUB_WORKSPACE"/tools/ramdisk.cpio
  else
    echo -e "${Yellow}- Warning: recovery.img not found, skipping Recovery integration"
    rm -rf "$GITHUB_WORKSPACE"/recovery_temp
  fi
else
  echo -e "${Yellow}- Warning: ${device}_recovery.zip not found, skipping Recovery integration"
fi

# Clean temporary directories
rm -rf "$GITHUB_WORKSPACE"/boot_unpack
rm -rf "$GITHUB_WORKSPACE"/vendor_boot_unpack
rm -rf "$GITHUB_WORKSPACE"/kernel

# Replace Overlays
echo -e "${Red}- Replacing Overlays"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/overlay.zip -d "$GITHUB_WORKSPACE"/images/product/overlay

# Add device_features files
echo -e "${Red}- Adding device_features files"
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/etc/device_features/*
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/features.zip -d "$GITHUB_WORKSPACE"/images/product/etc/device_features/

# Add ZRAM 1:1 whitelist
echo -e "${Red}- Adding ZRAM 1:1 whitelist"
sudo rm -rf "$GITHUB_WORKSPACE"/images/system_ext/etc/perfinit_bdsize_zram.conf
sudo cp -f "$GITHUB_WORKSPACE"/"${device}"_files/perfinit_bdsize_zram.conf "$GITHUB_WORKSPACE"/images/system_ext/etc

### Unify build.prop
echo -e "${Red}- Unifying build.prop"

sudo sed -i \
  -e "s/^ro\.build\.maintainer=.*/ro.build.maintainer=AviderMin/" \
  -e "s/^ro\.build\.contributors=.*/ro.build.contributors=YuKongA,Kyuofox,lingqiqi5211/" \
  "$GITHUB_WORKSPACE/images/system/system/build.prop"

### Batch Process build.prop
sudo find "$GITHUB_WORKSPACE/images/" \
  -path "$GITHUB_WORKSPACE/images/mi_ext" -prune -o \
  -type f -name 'build.prop' -print | while read -r port_build_prop; do

  sudo sed -i \
    -e "s/^build\.date=.*/build.date=${build_time}/" \
    -e "s/^build\.date\.utc=.*/build.date.utc=${build_utc}/" \
    -e "s|${port_os_version}|${vendor_os_version}|g" \
    -e "s|${port_base_line}|${origin_base_line}|g" \
    -e "s/^ro\.product\.product\.name=.*/ro.product.product.name=${device}/" \
    "$port_build_prop"

done

# EROFS-specific modifications
for erofs_build_prop in $(sudo find "$GITHUB_WORKSPACE"/images/ -type f -name 'build.prop' 2>/dev/null | xargs grep -rl 'ext4' | sort); do
  sudo sed -i 's/ext4//g' "$erofs_build_prop"
done

for vendor_build_prop in $(sudo find "$GITHUB_WORKSPACE"/"${device}"/ -type f -name "*build.prop"); do
  sudo sed -i 's/build.date=[^*]*/build.date='"${build_time}"'/' "${vendor_build_prop}"
  sudo sed -i 's/build.date.utc=[^*]*/build.date.utc='"${build_utc}"'/' "${vendor_build_prop}"
done

mi_ext_build_prop=$(sudo find "$GITHUB_WORKSPACE"/images/mi_ext/ -type f -name "build.prop")
mod_device=$(grep '^ro\.product\.mod_device=' "$mi_ext_build_prop" | cut -d'=' -f2-)
sudo find "$GITHUB_WORKSPACE"/images/product/ -name 'build.prop' | while read -r build_prop; do
    sed -i "s/\(.*\.build\.fingerprint=.*\/\)$mod_device\(\/.*\)/\1munch\2/g" "$build_prop"
done

# Remove wrapper / system app uninstall restrictions
mi_ext_build_iick=$(find "$GITHUB_WORKSPACE"/images/ -type f -name 'build.prop' 2>/dev/null | xargs grep -rl "ro.miui.support.system.app.uninstall.v2=true" | sort)
if [ -n "$mi_ext_build_iick" ]; then
  echo -e "${Red}- Removing system app uninstall restrictions"
  for ext_build in $(find "$GITHUB_WORKSPACE"/images/ -type f -name 'build.prop' 2>/dev/null | xargs grep -rl "ro.miui.support.system.app.uninstall.v2" | sort); do
    echo -e "${Yellow}- Found target file: $ext_build"
    sed -i "/ro.miui.support.system.app.uninstall.v2/d" "$ext_build"
  done
  find "$GITHUB_WORKSPACE"/images/mi_ext/ -type f -iname "*miui-uninstall*" -exec rm -f {} \;
  find "$GITHUB_WORKSPACE"/images/mi_ext/ -type f -iname "*sec_overlay*" -exec rm -f {} \;
  for files in MIUISecurityManager MIUIThemeStore; do
    appsui=$(find "$GITHUB_WORKSPACE"/images/product/data-app/ -type d -iname "*${files}*")
    if [ -n "$appsui" ]; then
      echo -e "${Yellow}- Found directory to debloat: $appsui"
      rm -rf "$appsui"
    fi
  done
fi

# Add media performance class support
for odm_build_prop in $(sudo find "$GITHUB_WORKSPACE"/"${device}"/odm -type f -name "build.prop"); do
  sudo sed -i ''"$(sudo sed -n '/ro.odm.build.version.sdk/=' "$odm_build_prop")"'a ro.odm.build.media_performance_class=33' "$odm_build_prop"
done

rom_security=$(sudo cat "$GITHUB_WORKSPACE"/images/system/system/build.prop | grep 'ro.build.version.security_patch=' | cut -d '=' -f 2)
sudo sed -i 's/ro.vendor.build.security_patch=[^*]*/ro.vendor.build.security_patch='"$rom_security"'/' "$GITHUB_WORKSPACE"/"${device}"/vendor/build.prop

rom_name=$(sudo cat "$GITHUB_WORKSPACE"/images/product/etc/build.prop | grep 'ro.product.product.name=' | cut -d '=' -f 2)
sudo sed -i 's/'"$rom_name"'/munch/' "$GITHUB_WORKSPACE"/images/product/etc/build.prop

# Port Xiaomi 13 haptic vibration effects
echo -e "${Red}- Porting Xiaomi 13 haptic vibration firmware"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/vibrator_firmware.zip -d "$GITHUB_WORKSPACE"/"${device}"/vendor/firmware/

# Debloat unnecessary apps
echo -e "${Red}- Debloating unnecessary apps"
apps=("MIGalleryLockscreen" "MIpay" "MIUIDriveMode" "MIUIDuokanReader" "MIUIGameCenter" "MIUINewHome" "MIUIYoupin" "MIUIHuanJi" "MIUIMiDrive" "MIUIVirtualSim" "ThirdAppAssistant" "XMRemoteController" "MIUIVipAccount" "MiuiScanner" "Xinre" "SmartHome" "MiShop" "MiRadio" "MIUICompass" "BaiduIME" "iflytek.inputmethod" "MIService" "MIUIEmail" "MIUIVideo" "MIUIMusicT" "Health" "iFlytekIME" "OS2VipAccount")
for app in "${apps[@]}"; do
  appsui=$(sudo find "$GITHUB_WORKSPACE"/images/product/data-app/ -type d -iname "*${app}*")
  if [[ -n $appsui ]]; then
    echo -e "${Yellow}- Found directory to debloat: $appsui"
    sudo rm -rf "$appsui"
  fi
done

# Remove unused system components
echo -e "${Red}- Removing unused system components"
apps=("MiAONService" "messaging" "EidService" "BSGameCenter" "subscreencenter")
for app in "${apps[@]}"; do
  appsui=$(sudo find "$GITHUB_WORKSPACE"/images/product/app/ -type d -iname "*${app}*")
  if [[ -n $appsui ]]; then
    echo -e "${Yellow}- Found directory to remove: $appsui"
    sudo rm -rf "$appsui"
  fi
done

# Modify screen density
Find_character() {
  FIND_FILE="$1"
  FIND_STR="$2"
  if grep -q "$FIND_STR" "$FIND_FILE"; then
    Character_present=true
    echo -e "${Yellow}- Found string: $2"
  else
    Character_present=false
    echo -e "${Yellow}- !String not found: $2"
  fi
}

Find_character "$GITHUB_WORKSPACE"/images/product/etc/build.prop persist.miui.density_v2
if [[ $Character_present == true ]]; then
  sudo sed -i 's/persist.miui.density_v2=[^*]*/persist.miui.density_v2=440/' "$GITHUB_WORKSPACE"/images/product/etc/build.prop
else
  sudo sed -i ''"$(sudo sed -n '/ro.miui.notch/=' "$GITHUB_WORKSPACE"/images/product/etc/build.prop)"'a persist.miui.density_v2=440' "$GITHUB_WORKSPACE"/images/product/etc/build.prop
fi

# Millet fix
Find_character "$GITHUB_WORKSPACE"/images/product/etc/build.prop ro.millet.netlink
if [[ $Character_present == true ]]; then
  sudo sed -i 's/ro.millet.netlink=[^*]*/ro.millet.netlink=30/' "$GITHUB_WORKSPACE"/images/product/etc/build.prop
else
  sudo sed -i ''"$(sudo sed -n '/ro.miui.notch/=' "$GITHUB_WORKSPACE"/images/product/etc/build.prop)"'a ro.millet.netlink=30' "$GITHUB_WORKSPACE"/images/product/etc/build.prop
fi

# Remove Adaptive Refresh Rate Pro
Find_character "$GITHUB_WORKSPACE"/images/product/etc/build.prop "ro.display.enable_pwm_switch"
if [[ $Character_present == true ]]; then
  sudo sed -i "/ro.display.enable_pwm_switch=true/d" "$GITHUB_WORKSPACE"/images/product/etc/build.prop
fi

# Migrate Rust runtime permissions file
src="$GITHUB_WORKSPACE"/images/mi_ext/product/etc/permissions/hyperos.rustruntime_v3.xml
dst="$GITHUB_WORKSPACE"/images/product/etc/permissions/hyperos.rustruntime_v3.xml
if [ -f "$src" ]; then
  echo -e "${Yellow}- Found and migrating Rust runtime permissions file: $src -> $dst"
  sudo mkdir -p "$(dirname "$dst")"
  sudo mv -f "$src" "$dst"
fi

# Fix AOD issues
echo -e "${Red}- Fixing AOD issues"
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/priv-app/MIUIAod
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/aod.zip -d "$GITHUB_WORKSPACE"/images/product/priv-app/

# Disable Dolby AC4 decoding
echo -e "${Red}- Disabling Dolby AC4 decoding"
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"/vendor/etc/media_codecs_dolby_audio.xml
sudo cp -f "$GITHUB_WORKSPACE"/"${device}"_files/media_codecs_dolby_audio.xml "$GITHUB_WORKSPACE"/"${device}"/vendor/etc/

# Fix Launcher permissions issue
desktop=$(sudo find "$GITHUB_WORKSPACE"/images/mi_ext/ -type f -name "system_launcher_private_permission.xml")
if [ -n "$desktop" ]; then
  echo -e "${Red}- Fixing Launcher permissions issue"
  echo -e "${Yellow}- Found file: $desktop"
  sudo mv -f "$desktop" "$GITHUB_WORKSPACE"/images/product/etc/permissions/
fi

# Complete IMS configuration
xml=$(sudo find "$GITHUB_WORKSPACE"/images/mi_ext/product/ -type f -name "vendor_miui.xml")
echo -e "${Red}- Completing IMS configuration"
sudo mv -f "$xml" "$GITHUB_WORKSPACE"/images/product/etc/

# Fix display resolution issues
echo -e "${Red}- Fixing display resolution issues"
sudo find "$GITHUB_WORKSPACE"/images/ -type f -name 'build.prop' | while read -r file; do
  echo -e "${Yellow}- Processing file: $file"
  sed -i '/ro\.sf\.lcd_sec_density/d' "$file"
  if grep -q '^ro\.sf\.lcd_density=' "$file"; then
    sed -i 's/^ro\.sf\.lcd_density=.*/ro.sf.lcd_density=440/' "$file"
  fi
done

# Clean unused configurations
echo -e "${Red}- Cleaning unused configurations"
keywords=("thermal.iec")
sudo find "$GITHUB_WORKSPACE"/images/ -type f -name 'build.prop' -print | while read -r port_build_prop; do
  for keyword in "${keywords[@]}"; do
    while IFS= read -r line; do
      if [[ "$line" == *"$keyword"* ]]; then
        echo -e "${Yellow}- Found target line: $line"
        sudo sed -i "/$line/d" "$port_build_prop"
      fi
    done < "$port_build_prop"
  done
done

# Replace camera calibration files
echo -e "${Red}- Replacing camera calibration files"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/CameraTools_beta.zip -d "$GITHUB_WORKSPACE"/images/product/app/

# Replace Rust Gallery
echo -e "${Red}- Replacing Rust Gallery"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/Gallery.zip -d "$GITHUB_WORKSPACE"/images/product/data-app/

# Remove redundant fingerprint payment services in Product
echo -e "${Red}- Removing redundant fingerprint payment services"
for files in IFAAService MipayService SoterService TimeService; do
  appsui=$(sudo find "$GITHUB_WORKSPACE"/images/product/ -type d -iname "*${files}*")
  if [[ -n "$appsui" ]]; then
    echo -e "${Yellow}- Found service directory: $appsui"
    sudo rm -rf "$appsui"
  fi
done

# Replace MSA ad service with stub APK
echo -e "${Red}- Replacing MSA ad service with stub"
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/app/MSA/*
sudo cp -f "$GITHUB_WORKSPACE"/"${device}"_files/MSA.apk "$GITHUB_WORKSPACE"/images/product/app/MSA

# Disable hardware thumbnail codecs
echo -e "${Red}- Disabling hardware thumbnail codecs"
system_build_prop=$(sudo find "$GITHUB_WORKSPACE"/images/system/system/ -type f -name "build.prop")
system_keyvalues=(
  "media.stagefright.thumbnail.prefer_hw_codecs=false"
)
for kv in "${system_keyvalues[@]}"; do
  key="${kv%%=*}"
  value="${kv#*=}"
  if grep -q "^$key=" "$system_build_prop"; then
    prop=$(grep "^$key=" "$system_build_prop" | cut -d'=' -f2-)
    if [ "$prop" != "$value" ]; then
      sed -i "s|^$key=.*|$key=$value|" "$system_build_prop"
    fi
  else
    sed -i "/# end of file/i $kv" "$system_build_prop"
  fi
done

# Add performance and display Props
echo -e "${Red}- Adding performance and display Props"
product_build_prop=$(sudo find "$GITHUB_WORKSPACE"/images/product/ -type f -name "build.prop")
keyvalues=(
  "ro.vendor.audio.dolby.spatial.profile=dynamic"
  "ro.vendor.display.touch.idle.enable=true"
  "ro.vendor.display.idle_default_fps=120"
  "ro.vendor.display.idle_default_fps.support=true"
  "ro.vendor.display.fod_monitor_default_fps=120"
  "persist.vendor.disable_idle_fps=true"
  "ro.vendor.display.ltpo.sync.tp=false"
  "ro.vendor.mi_sf.ltpo.support=true"
  "ro.vendor.mi_sf.enable_tp_idle_automode=true"
  "ro.vendor.mi_sf.enable_automode_for_maxfps_setting=true"
  "ro.vendor.mi_sf.support_automode_for_normalfps=true"
  "ro.vendor.mi_sf.set_gradient_idle_timer_ms=50000"
  "ro.vendor.mi_sf.support_gradient_idleframerate=true"
  "ro.vendor.display.video_or_camera_fps.support=true"
  "ro.vendor.display.set_fps_stat_timer_ms=250"
  "ro.miui.surfaceflinger_affinity=4-7"
  "ro.miui.affinity.sfui=4-7"
  "ro.miui.affinity.sfre=4-7"
  "ro.miui.affinity.sfuireset=4-7"
  "dalvik.vm.dex2oat-swap=true"
  "dalvik.vm.boot-dex2oat-cpu-set=0,1,2,3,4,5,6,7"
  "dalvik.vm.background-dex2oat-cpu-set=0,1,2,3,4,5,6,7"
  "debug.sf.set_idle_timer_ms=110"
  "persist.sys.miui_animator_sched.bigcores=4-6"
  "persist.sys.miui_animator_sched.sched_threads=2"
  "persist.sys.miui.sf_cores=4-7"
  "persist.vendor.display.miui.composer_boost=4-7"
  "persist.sys.miui_animator_sched.big_prime_cores=4-7"
  "persist.sys.minfree_def=73728,92160,110592,154832,482560,579072"
  "persist.sys.minfree_6g=73728,92160,110592,258048,663552,903168"
  "persist.sys.minfree_8g=73728,92160,110592,387072,1105920,1451520"
  "ro.surface_flinger.use_content_detection_for_refresh_rate=true"
  "ro.surface_flinger.set_idle_timer_ms=2147483647"
  "ro.surface_flinger.set_touch_timer_ms=2147483647"
  "ro.surface_flinger.set_display_power_timer_ms=2147483647"
  "persist.miui.extm.dm_opt.enable=true"
  "debug.game.video.support=true"
  "debug.game.video.speed=true"
)
for kv in "${keyvalues[@]}"; do
  key="${kv%%=*}"
  value="${kv#*=}"
  if grep -q "^$key=" "$product_build_prop"; then
    prop=$(grep "^$key=" "$product_build_prop" | cut -d'=' -f2-)
    if [ "$prop" != "$value" ]; then
      sed -i "s|^$key=.*|$key=$value|" "$product_build_prop"
    fi
  else
    sed -i "/# end of file/i $kv" "$product_build_prop"
  fi
done

# Enable AutoSingleLayer
echo -e "${Red}- Enabling AutoSingleLayer"
for vendor_build_prop in $(sudo find "$GITHUB_WORKSPACE"/"${device}"/ -type f -name "*build.prop"); do
  sudo sed -i 's/debug.sf.latch_unsignaled=[^*]*/debug.sf.latch_unsignaled='0'/' "${vendor_build_prop}"
  sudo sed -i 's/debug.sf.auto_latch_unsignaled=[^*]*/debug.sf.auto_latch_unsignaled='1'/' "${vendor_build_prop}"
done

# General modifications
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"/vendor/recovery-from-boot.p
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"/vendor/bin/install-recovery.sh
sudo unzip -o -q "$GITHUB_WORKSPACE"/tools/flashtools.zip -d "$GITHUB_WORKSPACE"/images

# Camera fix
echo -e "${Red}- Applying Camera fix"
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/priv-app/MiuiCamera/*
sudo cat "$GITHUB_WORKSPACE"/"${device}"_files/MiuiCamera.apk.1 "$GITHUB_WORKSPACE"/"${device}"_files/MiuiCamera.apk.2 "$GITHUB_WORKSPACE"/"${device}"_files/MiuiCamera.apk.3 >"$GITHUB_WORKSPACE"/"${device}"_files/MiuiCamera.apk
sudo cp -f "$GITHUB_WORKSPACE"/"${device}"_files/MiuiCamera.apk "$GITHUB_WORKSPACE"/images/product/priv-app/MiuiCamera/

# Fix bootloop on splash screen
echo -e "${Red}- Fixing splash screen bootloop"
sudo find "$GITHUB_WORKSPACE"/images/product/ -name 'build.prop' | while read -r build_prop; do
  sed -i 's/persist\.sys\.enhance_vkpipelinecache\.enable=true/persist.sys.enhance_vkpipelinecache.enable=false/g' "$build_prop"
done

# Fix splash screen reboot - Complete apex modules
echo -e "${Red}- Completing apex modules"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/apex.zip -d "$GITHUB_WORKSPACE"/images/system_ext/apex/
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/apex_ext.zip -d "$GITHUB_WORKSPACE"/images/system_ext/apex/

# Fix device mismatch popup on boot
echo -e "${Red}- Fixing boot device mismatch popup"
cp -f "$GITHUB_WORKSPACE"/"${device}"_files/manifest.xml "$GITHUB_WORKSPACE"/images/system_ext/etc/vintf/

# Fix missing baseband
echo -e "${Red}- Fixing missing baseband"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/lyra.zip -d "$GITHUB_WORKSPACE"/images/product/app/

# Replace boot animation
echo -e "${Red}- Replacing boot animation"
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/media/bootanimation.zip
sudo mv -f "$GITHUB_WORKSPACE"/"${device}"_files/bootanimation.zip "$GITHUB_WORKSPACE"/images/product/media

# Face unlock fix
echo -e "${Red}- Applying Face Unlock fix"
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/face.zip -d "$GITHUB_WORKSPACE"/images/product/app/

# Fix auto-brightness / disable thermal brightness throttling
echo -e "${Red}- Fixing auto-brightness"
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/etc/displayconfig/*
sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/displayconfig.zip -d "$GITHUB_WORKSPACE"/images/product/etc/displayconfig/

# Fix recent tasks crash when model is set to POCO
echo -e "${Red}- Fixing recent tasks crash on POCO model"
sudo sed -i 's/com.mi.android.globallauncher/com.miui.home/' "$GITHUB_WORKSPACE"/images/system_ext/etc/init/init.miui.ext.rc

# NFC fix
echo -e "${Red}- Applying NFC fix"
nfcnq=$(sudo find "$GITHUB_WORKSPACE"/images/ -type f -name "NQNfcNci.apk")
if [ ! -f "$nfcnq" ]; then
  sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/nfc_app.zip -d "$GITHUB_WORKSPACE"/images/product/pangu/system/app/
  sudo unzip -o -q "$GITHUB_WORKSPACE"/"${device}"_files/nfc_framework.zip -d "$GITHUB_WORKSPACE"/images/product/pangu/system/
fi

# Remove redundant NFC services
echo -e "${Red}- Removing redundant NFC services"
keywords=("Nfc_st" "com.st.android.nfc_extensions" "StNfcExtensionService")
for kw in "${keywords[@]}"; do
    find "$GITHUB_WORKSPACE"/images/ -depth -type d -iname "*${kw}*" -exec rm -rf {} +
done

# Merge pangu into system
pangu="$GITHUB_WORKSPACE"/images/product/pangu/system
sudo find "$pangu" -type d | sed "s|$pangu|/system/system|g" | sed 's/$/ u:object_r:system_file:s0/' >>"$GITHUB_WORKSPACE"/images/config/system_file_contexts
sudo find "$pangu" -type f | sed 's/\./\\./g' | sed "s|$pangu|/system/system|g" | sed 's/$/ u:object_r:system_file:s0/' >>"$GITHUB_WORKSPACE"/images/config/system_file_contexts
sudo cp -rf "$GITHUB_WORKSPACE"/images/product/pangu/system/* "$GITHUB_WORKSPACE"/images/system/system/
sudo rm -rf "$GITHUB_WORKSPACE"/images/product/pangu/system/*

# Restore missing overlays after removing mi_ext and pangu
echo -e "${Red}- Restoring overlays"
find "$GITHUB_WORKSPACE"/images/mi_ext/product/overlay -type f -name "*.apk" | while read -r overlays; do
  echo -e "${Yellow}- Found overlay file: $overlays"
  if [[ "$overlays" == *MiuiStkResOverlay.apk ]]; then
    file_size=$(stat -c %s "$overlays")
  fi
  mv -f "$overlays" "$GITHUB_WORKSPACE"/images/product/overlay/
  if [[ "$overlays" == *MiuiStkResOverlay.apk ]]; then
    original_dir=$(dirname "$overlays")
    truncate -s "$file_size" "$original_dir/MiuiStkResOverlay.apk"
  fi
done

# Align OTA update path
echo -e "${Red}- Aligning OTA update path"
for mod_device_build in $(sudo find "$GITHUB_WORKSPACE"/images/ -type f -name 'build.prop' 2>/dev/null | xargs grep -rl 'ro.product.mod_device=' | sort); do
  if echo "${date}" | grep -q "XM" || echo "${date}" | grep -q "DEV"; then
    sudo sed -i 's/ro.product.mod_device=[^*]*/ro.product.mod_device=munch/' "$mod_device_build"
  else
    sudo sed -i 's/ro.product.mod_device=[^*]*/ro.product.mod_device=munch_pre/' "$mod_device_build"
  fi
done

# Complete version information
echo -e "${Red}- Completing version information"
product_build_prop=$(sudo find "$GITHUB_WORKSPACE"/images/product/ -type f -name "build.prop")
mi_ext_build_prop=$(sudo find "$GITHUB_WORKSPACE"/images/mi_ext/ -type f -name "build.prop")
while IFS= read -r line; do
  echo -e "${Yellow}- Found string: $line"
  sudo sed -i "/ro.product.build.version.sdk_full/a\\$line" "$product_build_prop"
done < "$mi_ext_build_prop"

# Fix Tap-to-Share (OS 3.1 and above)
sudo mkdir -p "$GITHUB_WORKSPACE"/images/system/mi_ext/product/etc/cust_features
sudo mv "$GITHUB_WORKSPACE"/images/mi_ext/product/etc/cust_features/* "$GITHUB_WORKSPACE"/images/system/mi_ext/product/etc/cust_features
sudo cp -rf "$GITHUB_WORKSPACE"/"${device}"_files/device_features.xml -d "$GITHUB_WORKSPACE"/images/system/mi_ext/product/etc/cust_features/
sudo sed -i "/ro.vendor.nfc.mibeam/d" "$GITHUB_WORKSPACE"/"${device}"/vendor/build.prop
sudo sed -i ''"$(sudo sed -n '/ro.vendor.nfc.repair/=' "$GITHUB_WORKSPACE"/"${device}"/vendor/build.prop)"'a ro.vendor.nfc.mitouch=1' "$GITHUB_WORKSPACE"/"${device}"/vendor/build.prop
sudo find "$GITHUB_WORKSPACE"/"${device}"/vendor/etc/permissions -type f -iname "*beam*.xml" -delete

# Replace modified files and clean up redundant files
echo -e "${Red}- Replacing modified files and cleaning up"
sudo rm -rf "$GITHUB_WORKSPACE"/images/odm
sudo rm -rf "$GITHUB_WORKSPACE"/images/config/*odm*
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"/system_ext
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"/config/*system_ext*
sudo cp -r "$GITHUB_WORKSPACE"/"${device}"/* "$GITHUB_WORKSPACE"/images
sudo mv "$GITHUB_WORKSPACE"/images/firmware-update/boot.img "$GITHUB_WORKSPACE"/images/
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"
sudo rm -rf "$GITHUB_WORKSPACE"/"${device}"_files
End_Time "Feature and bug fixes"
### Feature & Bug Fixes Complete

### Build super.img (EROFS)
echo -e "${Red}- Starting super.img build"
Start_Time

partitions=("mi_ext" "odm" "product" "system" "system_ext" "vendor")

for partition in "${partitions[@]}"; do
  echo -e "${Red}- Building partition: $partition"
  sudo python3 "$GITHUB_WORKSPACE"/tools/fspatch.py "$GITHUB_WORKSPACE"/images/$partition "$GITHUB_WORKSPACE"/images/config/"$partition"_fs_config
  sudo python3 "$GITHUB_WORKSPACE"/tools/contextpatch.py "$GITHUB_WORKSPACE"/images/$partition "$GITHUB_WORKSPACE"/images/config/"$partition"_file_contexts None
  Start_Time
  sudo $erofs_mkfs --quiet -zlz4hc,9 -T 1230768000 --mount-point /$partition --fs-config-file "$GITHUB_WORKSPACE"/images/config/"$partition"_fs_config --file-contexts "$GITHUB_WORKSPACE"/images/config/"$partition"_file_contexts "$GITHUB_WORKSPACE"/images/$partition.img "$GITHUB_WORKSPACE"/images/$partition
  End_Time "Packing $partition (erofs)"
  eval "$partition"_size=$(du -sb "$GITHUB_WORKSPACE"/images/$partition.img | awk {'print $1'})
  sudo rm -rf "$GITHUB_WORKSPACE"/images/$partition
done

sudo rm -rf "$GITHUB_WORKSPACE"/images/config

Start_Time
$lpmake --metadata-size 65536 --super-name super --block-size 4096 \
  --partition mi_ext_a:readonly:"$mi_ext_size":qti_dynamic_partitions_a \
  --image mi_ext_a="$GITHUB_WORKSPACE"/images/mi_ext.img \
  --partition mi_ext_b:readonly:0:qti_dynamic_partitions_b \
  --partition odm_a:readonly:"$odm_size":qti_dynamic_partitions_a \
  --image odm_a="$GITHUB_WORKSPACE"/images/odm.img \
  --partition odm_b:readonly:0:qti_dynamic_partitions_b \
  --partition product_a:readonly:"$product_size":qti_dynamic_partitions_a \
  --image product_a="$GITHUB_WORKSPACE"/images/product.img \
  --partition product_b:readonly:0:qti_dynamic_partitions_b \
  --partition system_a:readonly:"$system_size":qti_dynamic_partitions_a \
  --image system_a="$GITHUB_WORKSPACE"/images/system.img \
  --partition system_b:readonly:0:qti_dynamic_partitions_b \
  --partition system_ext_a:readonly:"$system_ext_size":qti_dynamic_partitions_a \
  --image system_ext_a="$GITHUB_WORKSPACE"/images/system_ext.img \
  --partition system_ext_b:readonly:0:qti_dynamic_partitions_b \
  --partition vendor_a:readonly:"$vendor_size":qti_dynamic_partitions_a \
  --image vendor_a="$GITHUB_WORKSPACE"/images/vendor.img \
  --partition vendor_b:readonly:0:qti_dynamic_partitions_b \
  --device super:8589934592 \
  --metadata-slots 3 \
  --group qti_dynamic_partitions_a:8589934592 \
  --group qti_dynamic_partitions_b:8589934592 \
  --virtual-ab -F \
  --output "$GITHUB_WORKSPACE"/images/super.img
End_Time "Building super.img"

for partition in "${partitions[@]}"; do
  rm -rf "$GITHUB_WORKSPACE"/images/$partition.img
done
### super.img Build Complete

### Generate Flashable ROM Package
echo -e "${Red}- Generating flashable ROM package"
echo -e "${Red}- Compressing super.zst"
Start_Time
sudo find "$GITHUB_WORKSPACE"/images/ -exec touch -t 200901010000.00 {} \;
zstd -3 -f "$GITHUB_WORKSPACE"/images/super.img -o "$GITHUB_WORKSPACE"/images/super.zst --rm
End_Time "Compressing super.zst"

echo -e "${Red}- Creating flashable zip"
Start_Time
sudo $a7z a "$GITHUB_WORKSPACE"/zip/${device}-2in1_full-${port_os_version}.zip "$GITHUB_WORKSPACE"/images/* >/dev/null
sudo rm -rf "$GITHUB_WORKSPACE"/images
End_Time "Compressing flashable zip"

echo -e "${Red}- Naming final ROM package"
md5=$(md5sum "$GITHUB_WORKSPACE"/zip/${device}-2in1_full-${port_os_version}.zip)
echo "MD5=${md5:0:32}" >>$GITHUB_ENV
zip_md5=${md5:0:10}
rom_name="${device}-2in1_full-${port_os_version}-user-${android_version}.0-${zip_md5}-EROFS.zip"
sudo mv "$GITHUB_WORKSPACE"/zip/${device}-2in1_full-${port_os_version}.zip "$GITHUB_WORKSPACE"/zip/"${rom_name}"
echo "rom_name=$rom_name" >>$GITHUB_ENV
### Flashable ROM Package Complete
