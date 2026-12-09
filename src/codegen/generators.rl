INCLUDE "c/gen.rl"

(/ C code generation is nice for having a reference and immediate cross-compilation to everything else, but C's complicated type system should not dictate the structure of our IR, especially regarding scalars.

We want to treat all runtime numbers as full registers, and only constrain their size when storing to memory, or when manually truncating / converting. Which means the IR should only have full-sized signed and unsigned numbers.

The IR should be tailored towards direct machine code generation, and not towards C, even if the generated C code suffers a bit from this. But C compilers are mature enough anyway to optimise even sloppy code.

This means we first want to write the x86 codegen or RASM codegen. We want to start with some kind of binary executable type of format, instead of text-based. /)

::rlc::codegen
{
	(/
	UNION Generators {
		C: c::Generator;
		Interp: interp::Generator;
		//X86Dumb: x86::dumb::Generator;
	}/)

	comptime: interp::Interpreter;
	runtime: c::Generator;
}