//#![no_std]
//#![no_main]
//
//#[panic_handler]
//fn panic(_info: &core::panic::PanicInfo) -> ! {
//    unsafe {
//        core::arch::asm!("unimp", options(noreturn));
//    }
//}
//
//#[polkavm_derive::polkavm_import]
//extern "C" {
//    fn get_third_number() -> u32;
//}
//
//#[polkavm_derive::polkavm_export]
//extern "C" fn add_numbers(a: u32, b: u32) -> u32 {
//    a + b + unsafe { get_third_number() }
//}

const servicez = @import("servicez");
const std = @import("std");
const ReturnTy = servicez.ReturnTy;
const Reg = servicez.Reg;
const zig_version_api = servicez.zig_version_api;

export fn run() void {}

const GetThirdNumber = servicez.Import("get_third_number", 0, 1);
const GetFourthNumber = servicez.Import("get_fourth_number", 1, 1);

fn addNumbers(
    a0: Reg,
    a1: Reg,
    a2: Reg,
    a3: Reg,
    a4: Reg,
    a5: Reg,
) callconv(.c) ReturnTy {
    _ = .{ a2, a3, a4, a5 };
    const c = GetThirdNumber.trampoline(a0, a1, a2, a3, a4, a5);
    return @intCast(a0 + a1 + c);
}

fn addRemNumbers(
    a0: Reg,
    a1: Reg,
    a2: Reg,
    a3: Reg,
    a4: Reg,
    a5: Reg,
) callconv(.c) ReturnTy {
    const a = a0;
    const b = a1;
    const threshold = a2;
    const c = GetThirdNumber.trampoline(a0, a1, a2, a3, a4, a5);
    const d = GetFourthNumber.trampoline(threshold, a1, a2, a3, a4, a5);
    return @intCast(a + b + c - d);
}

const AddNumbers = servicez.Export("add_numbers", 2, 1, &addNumbers);
const AddRemNumbers = servicez.Export("add_rem_numbers", 2, 1, &addRemNumbers);

comptime {
    servicez.Declarations(&.{ AddNumbers, AddRemNumbers, GetThirdNumber, GetFourthNumber });
}
