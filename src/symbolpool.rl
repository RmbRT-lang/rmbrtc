(/ Here, we register all symbols that need to be resolved, whether they be types or values.
	After pre-parsing, when the full scope tree is assembled, we end up with a pool of symbol resolution requests, grouped by scope. We can then run an amortised symbol resolver here.
	
	Or maybe we do not want to group by scope, and rather just process them in the order in which they come? Which is essentially grouped by scope already. Though it would make the algorithm faster. We can allocate chunks of requests, so that we have batches. When resolving a multi-step symbol, the problem is that we quickly no longer end up in the same scope. /)

::rlc::sympool
{
	// we can actually try to resolve relative symbols (for members) at the end of a class scope. Then, all unresolved relative symbols MUST be in a namespace, and therefore global. Except for nested classes, though... So let us not do that, after all. Or, whenever we parse a new member, we can patch up all child class scopes. Since it is only identifiers per file, we should be at around 100 entries per class, which seems reasonable.
	(/ Algorithm:
		First batch together all relative requests for a scope.
		Then after all parsing is finished, we create a relative lookup table for each namespace, via patching. We can then solve all scope-relative requests via some patching and unpatching.
		However, we ideally want to resolve local references first, and also put those into the resolver. Which would mean the pre-parser would already have to understand the syntax. Otherwise, resolving names from within local scopes would not work properly.
		But actually, it should not be that much more work, hopefully. OR, we remember all per-class and per-namespace relative symbol LUTs permanently. /)
	RelRequest { BaseScope: Scope *; Name: Identifier; }

	RootRequest { Base }
}