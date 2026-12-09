
all:
	@. ./make.sh

selfdebug:
	@RLC_ST=0 RL_DEBUG_HEAP=0 gdbtui -q -ex "r src/main.rl ~/Code/RL/os/src/*.rl : out" ./a.out

selfhost:
	@RLC_ST=1 RL_DEBUG_HEAP=0 ./a.out src/main.rl ~/Code/RL/os/src/*.rl : out

asm:
	nano /tmp/asm.asm && nasm /tmp/asm.asm -o /tmp/asm.bin && ndisasm -b64 /tmp/asm.bin