(/ Type thoughts

	We could fit some parsing for globally occurring types into the preparser. Then we would only need function body parsing in the post-parser, and we would not have to revisit the entire scope tree. Then we do not have to run parsing code in the postparser stage 1, and would only have to execute the bytecode for the global types. And we could already allocate a pool of global type slots, and then the preparsed types would just refer to slots in that pool. The slots would then get evaluated in the postparser 1.

	After having the global scope tree resolved, we can then parse the function bodies and directly generate code from them with minimal need for patching. Some things might still need patching, though.

	We might first want to run everything through a name resolver, which can also be shared between expressions and types. This way, we can evaluate all types and expressions immediately.

	So actually, before we make a type pool for patching, we should have a symbol pool for patching.
/)

::rlc::typepool
{
	TYPE Slot := U4;

	Slot {
	}
}