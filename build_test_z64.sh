cd polkavm
#cargo build --release -p polkatool
cargo build -p polkatool
cd ..
bash build_riscv64
mkdir -p guests_out
./polkavm/target/debug/polkatool link  "$(ar t ./zig-out/lib/libprime.a)" -o guests_out/prime64.pvm
./polkavm/target/debug/polkatool link  "$(ar t ./zig-out/lib/libtest_z.a)" -o guests_out/test_z64.pvm
./polkavm/target/debug/polkatool link  "$(ar t ./zig-out/lib/libexample-hello-world.a)" -o  guests_out/hello64.pvm
./polkavm/target/debug/polkatool link  "$(ar t ./zig-out/lib/libmt.a)" -o guests_out/mt64.pvm
./polkavm/target/debug/polkatool link  "$(ar t ./zig-out/lib/libslh_dsa_verify.a)" -o guests_out/slh_dsa_verify.pvm
./polkavm/target/debug/polkatool link  "$(ar t ./zig-out/lib/libjam_render.a)" -o guests_out/jam_render.pvm
cp guests_out/hello64.pvm polkavm/guest-programs/output/example-hello-world.polkavm
cp guests_out/slh_dsa_verify.pvm polkavm/guest-programs/output/slh-dsa-verify.polkavm
cp guests_out/jam_render.pvm polkavm/guest-programs/output/jam-render.polkavm
#
#./polkavm/target/debug/polkatool link  ./zig-out/bin/test_z -o guests_out/test_z64.pvm
#./polkavm/target/debug/polkatool link  ./zig-out/bin/example-hello-world -o  guests_out/hello64.pvm
#./polkavm/target/debug/polkatool link  ./zig-out/bin/mt -o guests_out/mt64.pvm
#./polkavm/target/debug/polkatool link  ./zig-out/bin/example-hello-world -o polkavm/guest-programs/output/example-hello-world.polkavm
cd polkavm
cargo run -p hello-world-host
cargo run -p slh-dsa-verify-host
cargo run -p jam-render-host
cd ..
