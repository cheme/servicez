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
const zig_version_api = servicez.zig_version_api;

export fn run() void {}

const GetThirdNumber = servicez.Import("get_third_number", fn () u32);
const GetFourthNumber = servicez.Import("get_fourth_number", fn (u32) u32);

fn addNumbers(a: u32, b: u32) u32 {
    return a +% b +% GetThirdNumber.trampoline();
}

fn addRemNumbers(a: u32, b: u32, threshold: u32) u32 {
    const c = GetThirdNumber.trampoline();
    const d = GetFourthNumber.trampoline(threshold);
    return a +% b +% c -% d;
}

const AddNumbers = servicez.Export("add_numbers", &addNumbers);
const AddRemNumbers = servicez.Export("add_rem_numbers", &addRemNumbers);

comptime {
    servicez.Declarations(&.{ AddNumbers, AddRemNumbers, GetThirdNumber, GetFourthNumber });
}
