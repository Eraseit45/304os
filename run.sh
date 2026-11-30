#!/bin/bash

set -xue

QEMU=qemu-system-riscv32
ZIG=~/.zvm/bin/zig

$ZIG build 

case $1 in
  debug)
    $QEMU -machine virt -bios default -nographic -serial mon:stdio --no-reboot -S -gdb tcp:127.0.0.1:4454 -d unimp,guest_errors,int,cpu_reset -D qemu.log -kernel zig-out/bin/304os.elf
    ;;
  run)
    $QEMU -machine virt -bios default -nographic -serial mon:stdio --no-reboot -kernel zig-out/bin/304os.elf
    ;;
  *)
  echo "unknowned options"
  ;;
esac
