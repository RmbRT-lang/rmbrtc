INCLUDE "../../scoper/scope.rl"
INCLUDE "../../parser/parser.rl"
INCLUDE "../../parser/class.rl"
INCLUDE "../../parser/rawtype.rl"
INCLUDE "../../parser/enum.rl"
INCLUDE "../../parser/union.rl"
INCLUDE "../../parser/mask.rl"
INCLUDE "../../parser/function.rl"
INCLUDE "../../parser/field.rl"
INCLUDE "../../parser/symbolconstant.rl"
INCLUDE "../../parser/typedef.rl"
INCLUDE "../../parser/globalvariable.rl"
INCLUDE "../../parser/extern.rl"
INCLUDE "../../parser/ids.rl"

::rlc::compiler::stage1::parse {

	[T]PostParseQueue {
		Buckets: T[#]-std::Vec;
		EntryCount: U4;
		EntryAlloc: std::temp::Alloc-std::Alloc;

		init() VOID
		{
			Buckets.reserve(1024);
			EntryAlloc.Impl.{:custom(1*MI, 1*MI)};
		}

		delete() VOID
		{
			EntryAlloc.Impl.delete();
			Buckets.clear_delete();
		}

		// Only intended for clearing up after the first dummy workload.
		clear_reuse() VOID --
		{
			EntryCount := 0;
			Buckets.clear_reuse();
			EntryAlloc.Impl.clear_and_optimise(0);
		}

		// Add a new entry, return its ID.
		THIS += (v: T) U4 --
		{
			IF(EntryAlloc.Impl.LastChunk.Size // guard against reset.
			&& EntryAlloc.Impl.try_grow_last_allocation_by(SIZEOF(T)))
			{
				bucket: T[#] & := Buckets[##Buckets-1];
				bucket[][##bucket] := v;
				++##bucket;
			} ELSE {
				obj ::= EntryAlloc.[T]alloc();
				Buckets += obj[FOR 1];
				obj->{v};
			}

			= ++EntryCount;
		}

		# ## THIS U4 -- := EntryCount;
	}

	Preparsed {
		Span: parser::TokenSpan;
		Ns: parser::NamespaceID;
		Ms: parser::MemberScopeID;
	}
	PreparsedBody {
		Core: Preparsed;
		Args: parser::ArgsID;
	}

	PreparsedSpecialCtorBody {
		Core: Preparsed;
		ArgName: FileLocalIdentifier;
	}

	clear_reuse() VOID
	{
		mempool::reset();
		FileTokens.clear_reuse();
		
		Types.clear_reuse();
		Arguments.clear_reuse();
		Returns.clear_reuse();
		Expressions.clear_reuse();
		Bodies.clear_reuse();
		SpecialCtorBodies.clear_reuse();

		Namespaces.clear_reuse();
		MemberScopes.clear_reuse();
	}

	// Caches the file contents of all code files.
	FileTokens: tok::FileTokenView-std::Vec;


	Types:             Preparsed               -PostParseQueue;
	Arguments:         Preparsed               -PostParseQueue;
	Returns:           PreparsedBody           -PostParseQueue;
	Expressions:       Preparsed               -PostParseQueue;

	Bodies:            PreparsedBody           -PostParseQueue;
	SpecialCtorBodies: PreparsedSpecialCtorBody-PostParseQueue;

	// TODO: instead of pointers, just store them here directly, so that we touch fewer cachelines when looking them up (fixed address calculation).
	// TODO: when we replace this, we also need to adjust the namespace postprocessing logic. We no longer need recursive namespace descent, but we will need backpointers / parent references in namespaces. But then we can also save one vector allocation per namespace (the .Namespaces field).
	Namespaces: scoper::Namespace -std::Vec;
	// TODO: when we replace this, we also need to adjust how member scopes get post-processed. But this should also be similar to what we do for namespaces. Then we can also remove the recursive part for the member scopes, and no longer even need the dumb switch loop.
	MemberScopes: parser::Members -std::Vec;

	namespace(id: parser::NamespaceID) scoper::Namespace \ -- := &Namespaces[:ok(id.ID)];
	member_scope(id: parser::MemberScopeID) parser::Members * -- {
		IF!(id) = NULL;
		= &MemberScopes[:ok(id.ID)];
	}
	member_scope_ok(id: parser::MemberScopeID) parser::Members \ --
		:= &MemberScopes[:ok(id.ID)];


	init() VOID {
		FileTokens.reserve(2048);

		Types.init();
		Arguments.init();
		Returns.init();

		Expressions.init();
		Bodies.init();
		SpecialCtorBodies.init();

		Namespaces.reserve(2048);
		rootScope ::= &(Namespaces += ());
		rootScope->Entries.reserve(1<<16);

		MemberScopes.reserve(16 * KI);
	}
}
::rlc::compiler::stage1::parse CodeParser
{
	Output { } // Currently, we have no per-job output. Instead, we have one output once all parsing of all files is complete.

	Input {
		Tokens: @(CACHELINE) tok::FileTokenView;
		LocalIds: U2;
		GlobalIds: U2; // Global ID count at time of this file.
		File: src::File;

		IsDummy: BOOL;
	}

	// Local -> LocalDecl
	LocalDeclLut: FileDeclIdentifier[];
	// Global -> LocalDecl
	GlobalToLocalDeclLut: FileDeclIdentifier[];
	LocalIds: U2;
	LocalDecls: U2;

	// We need this because we do not know how large the number of decl IDs is in a file before we finished parsing it. So we first allocate member lookup tables here.
	PessimisticMemberAlloc: std::temp::Alloc;
	ShrunkMemberAlloc:      std::temp::Alloc; // Has a serious performance benefit (~20%).

	{}:
		PessimisticMemberAlloc := :custom(512*KI, 512*KI),
		ShrunkMemberAlloc := :custom(512*KI, 512*KI);

	STATIC name() CHAR#[#] -- := "code preparser";

	Ns: parser::NamespaceID;
	Ms: parser::MemberScopeID;

	handle_job(in: Input &, out: Output *, U4) {BOOL, U4}
	{
		// Remember tokens for later.
		IF!(in.File < ##FileTokens)
		{
			FileTokens.resize_bare(in.File+1);
		}
		ASSERT(##FileTokens > in.File);
		FileTokens[:ok(in.File)] := in.Tokens; // copy, let the toker reuse the buffer.

		// Global/Local ID buffers
		LocalIds := in.LocalIds;
		LocalDecls := 0;
		LocalDeclLut := ident::LocalToFileDeclAlloc.[FileDeclIdentifier]alloc_raw_array(in.LocalIds+1)[];

		std::mem::zero_array(LocalDeclLut[FOR LocalIds+1]); // 0-init.

		ident::LocalToFileDeclLUTs[in.File] := LocalDeclLut;

		{
			lut ::= ident::GlobalToFileDeclAlloc.[FileDeclIdentifier]alloc_raw_array(in.GlobalIds);
			std::mem::zero_array(lut);
			GlobalToLocalDeclLut := lut[];
			ident::GlobalToFileDeclLUTs[in.File] := lut;
		}

		member_scopes_start ::= ##MemberScopes;

		// 2. pre-parse global scope entries into the global scope tree. Populate global scope lookups. Function bodies, expressions, and type names are skipped via matching parentheses.
		p: rlc::parser::Parser(FileTokens[:ok(in.File)], in.File);
		WHILE(!p.eof())
			preparse_ns_entry(p, namespace(0), NULL);

		// 3. Post-process the member scopes in the file, giving them the ##LocalDeclIds capacity for their LUTs (i.e., no bounds checks needed), and create scope-relative lookup tables.
		ids ::= LocalDecls;
		FOR(MemberScopes![FROM member_scopes_start])
		{
			finalise_members(&IT);
			IF(IT.NeedsInnerLUT) IT.post_process(ids);
		}


		ASSERT(Ns.ID == 0);
		ASSERT(!Ms);

		ShrunkMemberAlloc.clear_and_optimise(4*KI);
		PessimisticMemberAlloc.clear_and_optimise(4*KI);

		IF(in.IsDummy)
		{
			stage1::parse::clear_reuse();
			ident::GlobalToFileDeclAlloc.clear_and_optimise(0);
			ident::LocalToFileDeclAlloc.clear_and_optimise(0);
			std::mem::zero_array(ident::GlobalDeclsLut[#]);
			ident::GlobalDeclCount := 1;
		}

		= (!in.IsDummy, in.File);
	}

	PRIVATE span_impl(start: U4, p: parser::Parser &) Preparsed --
		:= ((p.File, start, p.progress()), Ns, Ms);
	todo_token_span(start: U4, p: parser::Parser &) parser::TokenSpan --
		:= (p.File, start, p.progress());
	type_token_span(start: U4, p: parser::Parser &) parser::TypeID --
		:= Types += span_impl(start, p);
	expression_token_span(start: U4, p: parser::Parser &) parser::ExpressionID --
		:= Expressions += span_impl(start, p);
	return_token_span(start: U4, p: parser::Parser &, args: parser::ArgsID) parser::RestID --
		:= Returns += (span_impl(start, p), args);
	body_token_span(start: U4, p: parser::Parser &, args: parser::ArgsID) parser::BodyID --
		:= Bodies += (span_impl(start, p), args);
	special_ctor_body_token_span(start: U4, p: parser::Parser &, argName: FileLocalIdentifier) parser::SpecialCtorBodyID --
		:= SpecialCtorBodies += (span_impl(start, p), argName);
	args_token_span(start: U4, p: parser::Parser &) parser::ArgsID --
		:= Arguments += span_impl(start, p);

	// TODO: see how we want to actually access the tests again later on. Based on that, we want to redo this structure, probably.
	PreparsedTests {
		Entry {
			{BARE};

			scope: scoper::Namespace \;
			name_str: tok::StringPayload;
			span: parser::TokenSpan;
			Next: Entry *; // Entries are allocated in a bump allocator, but we cannot guarantee continuity, so we have a linked list.
		}

		TestList {
			First: Entry *;
			Last:  Entry *;
		}

		Alloc: std::temp::Alloc - std::Alloc;
		Tests: TestList;

		{}: Alloc := :custom(64*KI, 64*KI);

		register_test(scope: scoper::Namespace \, span: parser::TokenSpan, name: tok::StringPayload) VOID
		{
			e ::= Alloc.[Entry]alloc();
			e->scope := scope;
			e->name_str := name;
			e->span := span;
			e->Next := NULL;
			IF!(Tests.Last)
				Tests.First := e;
			ELSE
				Tests.Last->Next := e;
			Tests.Last := e;
		}
	}
	preparsedTests: PreparsedTests;

	preparse_ns_entry(
		p: parser::Parser &,
		scope: scoper::Namespace \,
		template: parser::TokenSpan) VOID
	{
		old_ns ::= Ns;
		Ns := scope->Id;

		// Namespace entries use the global identifier IDs. Never register a local ID in a namespace.
		// All other scopes use file-local IDs for members, allowing for smaller LUTs and better cache coherence.

		TRY SWITCH(p.type())
		{
		:identifier:
		{
			at ::= p.progress();  name ::= p.payload().Identifier.Global;  p.next();

			global_decl_name ::= global_to_decl_name(name);

			entry ::= scope->ensure(global_decl_name);

			SWITCH(p.type())
			{
			:parentheseOpen: {
				out ::= mempool::[parser::Function]alloc_unhashed_t();
				preparse_function(p, out.(0), name, template);
				entry->set_value(:Function(out.(1)), name, at, p);
			}
			:braceOpen: {
				out ::= mempool::[parser::Class]alloc_unhashed_t();
				preparse_class(p, out.(0), name, template);
				entry->set_nonvalue(:Class(out.(1)), name, at, p);
			}
			:colon: {
				IF(template)
					p.fail("Variables cannot be templated");

				out ::= mempool::[parser::GlobalVariable]alloc_unhashed_t();
				preparse_global_variable(p, out.(0), name);
				entry->set_value(:Variable(out.(1)), name, at, p);
			}
			:virtual, :abstract, :final:
			{
				out ::= mempool::[parser::Class]alloc_unhashed_t();
				preparse_class(p, out.(0), name, template);
				entry->set_nonvalue(:Class(out.(1)), name, at, p);
			}
			:minusGreater:
			{
				out ::= mempool::[parser::Class]alloc_unhashed_t();
				preparse_class(p, out.(0), name, template);
				entry->set_nonvalue(:Class(out.(1)), name, at, p);
			}
			}
		}
		:doubleColon:
		{
			IF(template)
				p.fail("Namespaces cannot have templates");

			p.next();
			name ::= p.expect(:identifier).Identifier.Global;
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			pentry ::= &entry->NonValue;

			child_ns: scoper::Namespace *;// (NOINIT);

			IF(pentry->Type == :Namespace)
			{
				// Merge / reuse existing namespace.
				child_ns := pentry->Mem.Namespace.get();
			} ELSE IF(pentry->Type == :Nil)
			{
				// Nil: insert new namespace.
				ns_id: parser::NamespaceID := ##Namespaces;
				ns_entry ::= &(Namespaces += ());
				child_ns := ns_entry;
				child_ns->Parent := Ns;
				child_ns->Id := ns_id;
				pentry->Type := :Namespace;
				pentry->Mem := :Namespace(ns_id);
				scope->Namespaces += (global_decl_name.V, ns_id);
			} ELSE
			{
				p.fail("Symbol ", ident::get(name) ," redefined as namespace, was ", std::str::enum(pentry->Type));
			}

			IF(p.consume(:braceOpen))
			{
				WHILE(!p.consume(:braceClose))
					preparse_ns_entry(p, child_ns, NULL);
			} ELSE preparse_ns_entry(p, child_ns, NULL);
		}
		:parentheseOpen: {
			at ::= p.progress();
			out ::= mempool::[parser::Rawtype]alloc_unhashed_t();
			preparse_rawtype(p, out.(0), template);
			name ::= out.(0)->Name;
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			entry->set_nonvalue(:Rawtype(out.(1)), name, at, p);
		}
		:bracketOpen: {
			IF(template)
				p.fail("already had a template declaration");
			start ::= p.progress();
			p.skip_nesting();
			tpl ::= todo_token_span(start, p);
			IF(##tpl == 2) tpl := NULL;
			preparse_ns_entry(p, scope, tpl);
		}
		:enum: {
			IF(template)
				p.fail("Enums cannot be templated");

			at ::= p.progress();
			start ::= p.progress();
			p.next();

			name ::= p.expect(:identifier).Identifier.Global;
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			out ::= mempool::[parser::Enum]alloc_unhashed_t();
			entry->set_nonvalue(:Enum(out.(1)), name, at, p);
			preparse_enum(p, out.(0), name);
		}
		:extern: {
			IF(template)
				p.fail("External symbols cannot be templated");

			at ::= p.progress();
			start ::= p.progress();
			p.next();


			linkname: Identifier (0);
			IF(p.consume(:bracketOpen))
			{
				linkname := p.expect(:identifier).Identifier.Global;
				p.expect(:bracketClose);
			}


			start := p.progress();
			name ::= p.expect(:identifier).Identifier.Global;
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			
			punct ::= p.type();
			expect ::= tok::Type::FLAGS(:colon, :parentheseOpen);
			IF!(expect >> U1 punct & (U4 punct < 64))
				p.fail("expected ':' or '('");

			IF(punct == :colon)
			{
				p.next();
				out ::= mempool::[parser::ExternVariable]alloc_unhashed_t();
				out.(0)->Name := name;
				type_start ::= p.progress();
				p.skip_nesting_until(:semicolon);
				type ::= type_token_span(type_start, p);
				out.(0)->Type.Preparse := type;
				entry->set_value(:ExternVariable(out.(1)), name, at, p);
			} ELSE
			{
				out ::= mempool::[parser::ExternFunction]alloc_unhashed_t();
				out.(0)->Name := name;
				p.expect(:parentheseOpen);
				args_start ::= p.progress();
				p.skip_until_nesting_ends();
				args ::= args_token_span(args_start, p);
				p.expect(:parentheseClose);
				out.(0)->Args := args;

				type_start ::= p.progress();
				p.skip_nesting_until(:semicolon);
				rest ::= return_token_span(type_start, p, args);
				out.(0)->Rest.Preparse := rest;

				entry->set_value(:ExternFunction(out.(1)), name, at, p);
			}
			p.next(); // ;
		}
		:export: {
			IF(template)
				p.fail("Exported symbols cannot be templated");

			at ::= p.progress();
			start ::= p.progress();
			p.next();


			link_name: rlc::Identifier;
			IF(p.consume(:bracketOpen))
			{
				link_name := p.expect(:identifier).Identifier.Global;
				p.expect(:bracketClose);
			}

			start := p.progress();
			name ::= p.expect(:identifier).Identifier.Global;
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			
			punct ::= p.type();
			expect ::= tok::Type::FLAGS(:colon, :parentheseOpen);
			IF!(expect >> U1 punct & (U4 punct < 64))
				p.fail("expected ':' or '('");

			SWITCH(punct)
			{
			:colon: {
				out ::= mempool::[parser::ExportVariable]alloc_unhashed_t();
				out.(0)->LinkName := link_name;

				preparse_global_variable(p, &out.(0)->Var, name);
				entry->set_value(:ExportVariable(out.(1)), name, at, p);
			}
			:parentheseOpen: {
				out ::= mempool::[parser::ExportFunction]alloc_unhashed_t();
				out.(0)->LinkName := link_name;

				preparse_function(p, &out.(0)->Fn, name, template);
				entry->set_value(:ExportFunction(out.(1)), name, at, p);
			}
			DEFAULT: p.fail("expected ':' or '('");
			}
		}
		:mask: {
			at ::= p.progress();
			start ::= p.progress();
			p.next();

			name ::= p.expect(:identifier).Identifier.Global;
			out ::= mempool::[parser::Mask]alloc_unhashed_t();
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			out.(0)->Name := name;
			preparse_mask(p, out.(0), name);
			entry->set_nonvalue(:Mask(out.(1)), name, at, p);
		}
		:test: {
			IF(template)
				p.fail("Tests cannot be templated");

			start ::= p.progress();
			p.next();


			name ::= p.ext_payload_expect(:string_quote).String;
			p.skip_braces();
			preparsedTests.register_test(scope, todo_token_span(start, p), name);
		}
		:union: {
			at ::= p.progress();
			p.next();


			name ::= p.expect(:identifier).Identifier.Global;
			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			out ::= mempool::[parser::Union]alloc_unhashed_t();
			preparse_union(p, out.(0), name, template);
			entry->set_nonvalue(:Union(out.(1)), name, at, p);
		}
		:type: {
			p.next();

			at ::= p.progress(); p.next();
			name ::= p.expect(:identifier).Identifier.Global;

			global_decl_name ::= global_to_decl_name(name);
			entry ::= scope->ensure(global_decl_name);
			out ::= mempool::[parser::Typedef]alloc_unhashed_t();
			preparse_typedef(p, out.(0), name, template);
			entry->set_nonvalue(:Typedef(out.(1)), name, at, p);
		}
		} CATCH(err: CHAR #*) {
			p.fail("expected namespace entry: ", std::str::c(err[]));
		}

		Ns := old_ns;
	}

	preparse2() VOID
	{
		FOR(Namespaces!)
		{
			next ::= &(&IT)[##RANGE == IOTA+1 ?? 0 : 1];
			next_2 ::= &(&IT)[##RANGE == IOTA+2 ?? 0 : 2];
			PREFETCH_READ next->Entries.data();
			PREFETCH_READ next_2;
			PREFETCH_READ next->Parent.get();
			IT.post_process();
		}

		// 3. fully parse everything, immediately resolving all things to their proper scope entries. -- actually, this does not happen yet. We want a separate stage for this, after we have the fully populated global scope.

		// We only parse those things that have internal scopes and define things inside that get looked up from the outside.

		RETURN; // it makes no sense to not parse these things when they first appear, I think.

		// 4. instantiate, type check, code gen, etc.
	}

	consume_vmode(p: parser::Parser &) parser::Class::DeclMode -- {
		t ::= p.type();
		mask ::= tok::Type::FLAGS(:abstract, :final, :virtual);
		match ::= (U4 t < 64) & mask >> U1 t;

		p.next_if(match);

		// map from token type to Class::DeclMode.
		= >( MASK(match) & (U1 t - U1 tok::Type::abstract +1) );
	}

	extract_abstractness(p: parser::Parser &) parser::Abstractness {
		t ::= p.type();
		mask ::= tok::Type::FLAGS(:abstract, :final, :virtual, :override);
		match ::= (U4 t < 64) & mask >> U1 t;

		p.next_if(match);

		// map from token type to parser::Abstractness.
		p.next();

		= >(  MASK(match) & (U1 t - U1 tok::Type::abstract +1)  );
	}

	parser_from_span(span: parser::TokenSpan#&) parser::Parser --
		:= (FileTokens[span.File], span.File);

	ENUM Members {
		Constructors,
		Fields,
		Functions,
		Types
	}

	AllocMembers {
		Save: std::temp::Alloc::Checkpoint;
		Ms: parser::Members \;
	}

	// Call when starting to parse a member scope.
	alloc_members(
		out: parser::MemberScopeID \,
		ops: parser::Operators *,
		ctors: parser::Constructors *,
		needs_inner_lut: BOOL) AllocMembers
	{
		id ::= ##MemberScopes;
		*out := id;
		m ::= &(MemberScopes += BARE);
		m->Id := id;
		m->Parent := Ms;

		s ::= PessimisticMemberAlloc.save();
		max_cap ::= LocalIds;
		m->IdLut := PessimisticMemberAlloc.[parser::Members::LUTEntry-Handle]alloc_raw_array(max_cap)[FOR 0];
		m->Entries := PessimisticMemberAlloc.[{U2, parser::Members::LUTEntry-Handle}]alloc_raw_array(max_cap)[FOR 0];

		m->InnerLutV := NULL;
		m->InnerLutNV := NULL;

		m->NeedsInnerLUT := (!IsInMember && needs_inner_lut);

		IF(ops)
		{
			ops->{};
			ops->Binary.Ops :=
				PessimisticMemberAlloc.[parser::PreparsedBinaryOperator]alloc_raw_array(
					###parser::BinaryOperator);
			ops->Prefix.Ops :=
				PessimisticMemberAlloc.[parser::PreparsedPrefixOperator]alloc_raw_array(
					###parser::PrefixOperator);
			ops->Postfix.Ops :=
				PessimisticMemberAlloc.[parser::PreparsedPostfixOperator]alloc_raw_array(
					###parser::PostfixOperator);
		}

		IF(ctors)
		{
			ctors->{};
			ctors->NamedCtors := PessimisticMemberAlloc.[parser::CustomCtor-Handle]alloc_raw_array(max_cap)[FOR 0];
			ctors->NamedCtorEntries := PessimisticMemberAlloc.[{FileDeclIdentifier, parser::CustomCtor-Handle}]alloc_raw_array(max_cap)[FOR 0];
		}
		= (s, m);
	}

	// Call this after parsing the member scope.
	shrink_members(
		m: parser::Members \,
		ops: parser::Operators *,
		ctors: parser::Constructors *,
		s: std::temp::Alloc::Checkpoint #&) VOID
	{
		// We can move these directly into the mempool.
		m->Entries := mempool::insert_unhashed_array(m->Entries).(0);

		// We do not yet know the final maximum capacity for members.
		idlut ::= ShrunkMemberAlloc.[parser::Members::LUTEntry-Handle]alloc_raw_array(##m->IdLut);
		FOR(m->IdLut) idlut[][IOTA].{ IT }; // FOR(idlut, m->IdLut) LHS.{ RHS };
		m->IdLut := idlut;

		IF(ops)
		{
			pre ::= mempool::[parser::PreparsedPrefixOperator]alloc_unhashed_array(##ops->Prefix).(0);
			post ::= mempool::[parser::PreparsedPostfixOperator]alloc_unhashed_array(##ops->Postfix).(0);
			bin ::= mempool::[parser::PreparsedBinaryOperator]alloc_unhashed_array(##ops->Binary).(0);

			{
				v ::= &ops->Prefix; arr ::= pre;

				count ::= ##*v;
				flags ::= v->Present;
				FOR(i ::= 0; i < count; i++)
				{
					op ::= FIRST1POS flags;
					flags ^= 1<<op;
					arr[i] := v->Ops[op];
				}
				v->Ops := arr;
			}

			{
				v ::= &ops->Postfix; arr ::= post;

				count ::= ##*v;
				flags ::= v->Present;
				FOR(i ::= 0; i < count; i++)
				{
					op ::= FIRST1POS flags;
					flags ^= 1<<op;
					arr[i] := v->Ops[op];
				}
				v->Ops := arr;
			}

			{
				v ::= &ops->Binary; arr ::= bin;

				count ::= ##*v;
				flags ::= v->Present;
				FOR(i ::= 0; i < count; i++)
				{
					op ::= FIRST1POS flags;
					flags ^= 1<<op;
					arr[i] := v->Ops[op];
				}
				v->Ops := arr;
			}
		}

		IF(ctors)
		{
			// We can move these directly into the mempool.
			ctors->NamedCtorEntries := mempool::insert_unhashed_array(ctors->NamedCtorEntries).(0);

			// We do not yet know the final maximum capacity for members.
			idlut ::= ShrunkMemberAlloc.[parser::Members::LUTEntry-Handle]alloc_raw_array(##m->IdLut);
			FOR(m->IdLut) idlut[][IOTA].{ IT }; // FOR(idlut, m->IdLut) LHS.{ RHS };
			m->IdLut := idlut;
		}

		PessimisticMemberAlloc.restore(s);
	}

	// Call this when a file is fully parsed.
	finalise_members(m: parser::Members \) VOID
	{
		new ::= mempool::[parser::Members::LUTEntry-Handle]alloc_unhashed_array(
			LocalDecls).(0);

		FOR(m->IdLut) new[IOTA].{ IT };
		FOR(new[FROM ##m->IdLut]) IT.{ };

		m->IdLut := new;
	}

	preparse_class(
		p: parser::Parser &,
		out: parser::Class \,
		name: Identifier,
		template: parser::TokenSpan) VOID
	{
		out->Name := name;
		out->File := p.File;
		out->Templates := template;
		out->Decl := consume_vmode(p);

		alloc ::= alloc_members(&out->Members, &out->Ops, &out->Ctors, TRUE);

		// Inheritance.
		inheritance: parser::TokenSpan;
		IF(p.consume(:minusGreater))
		{
			_: parser::Trace(&p, "class inheritance");

			inh_start ::= p.progress();
			p.skip_nesting_until(:braceOpen, :semicolon);
			inheritance := todo_token_span(inh_start, p);
		}

		out->Inheritance := inheritance;

		IF(p.consume(:semicolon))
			RETURN;

		p.expect(:braceOpen);

		_: parser::Trace(&p, "class");

		vis: rlc::Visibility := :public;
		WHILE(!p.consume(:braceClose))
			preparse_member(p, alloc.Ms, &out->Ctors, &out->Ops, NULL, :none, &vis, FALSE,
				Members::FLAGS(:Constructors, :Fields, :Functions, :Types));

		shrink_members(alloc.Ms, &out->Ops, &out->Ctors, alloc.Save);
	}

	preparse_rawtype(
		p: parser::Parser &,
		out: parser::Rawtype \,
		template: parser::TokenSpan #&) FileLocalIdentifier
	{
		out->Templates := template;
		out->File := p.File;

		p.expect(:parentheseOpen);
		start ::= p.progress();
		cls ::= p.skip_until_nesting_ends_or(:comma);
		out->Size := expression_token_span(start, p);
		p.next();
		IF(cls == :comma)
		{
			start := p.progress();
			p.skip_until_nesting_ends();
			out->Alignment := expression_token_span(start, p);
			p.expect(:parentheseClose);
		}

		name ::= p.expect(:identifier).Identifier;
		local_name ::= name.FileLocal;
		out->Name := name.Global;

		IF(p.consume(:semicolon))
			RETURN local_name;

		_: parser::Trace(&p, "rawtype");

		p.expect(:braceOpen);

		alloc ::= alloc_members(&out->Members, &out->Ops, &out->Ctors, TRUE);

		vis: Visibility := :public;
		WHILE(!p.consume(:braceClose))
			preparse_member(p, alloc.Ms, &out->Ctors, &out->Ops, NULL, :none, &vis, FALSE,
				Members::FLAGS(:Constructors, :Functions, :Types));

		shrink_members(alloc.Ms, &out->Ops, &out->Ctors, alloc.Save);

		= local_name;
	}

	preparse_enum(p: parser::Parser &, out: parser::Enum \, name: Identifier) VOID
	{
		p.expect(:braceOpen);

		IF(p.consume(:braceClose))
			RETURN;

		_: parser::Trace(&p, "enum");

		out->Name := name;
		out->File := p.File;
		out->DefaultField := -1;
		out->TruthyFields := 0;

		alloc ::= alloc_members(&out->Members, NULL, NULL, FALSE);

		DO(entry_val ::= 0)
		{
			at ::= p.progress();

			IF(out->TruthyFields && entry_val >= 64)
				p.fail("An enum with '?'-tagged fields must not have more than 64 entries");

			IF(p.consume(:asterisk))
			{
				IF(out->DefaultField != -1)
					p.fail_before("Only one field can be tagged '*'");
				out->DefaultField := entry_val;
			}

			out->TruthyFields |= U8 BOOL p.consume(:questionMark) << entry_val;

			ident ::= p.expect(:identifier).Identifier;
			dedup_id ::= local_to_decl_name(ident);

			main_entry ::= &alloc.Ms->ensure(dedup_id)->Value;
			IF(main_entry->Type)
				p.fail_pos(at, "duplicate enum constant");
			main_entry->Type := :EnumConstant;
			main_entry->Visibility := :public;
			main_entry->Entry := :EnumConstant(entry_val, dedup_id);

			WHILE(p.consume(:colonEqual))
			{
				at ::= p.progress();
				alias ::= p.expect(:identifier).Identifier;
				dedup_alias_id ::= local_to_decl_name(alias);

				alias_entry ::= &alloc.Ms->ensure(dedup_alias_id)->Value;
				IF(alias_entry->Type)
					p.fail_pos(at, "duplicate enum constant");
				alias_entry->Type := :EnumConstant;
				alias_entry->Visibility := :public;
				alias_entry->Entry := :EnumConstant(entry_val, dedup_alias_id);
			}
		} FOR(p.consume(:comma); ++entry_val)

		p.expect(:braceClose);

		shrink_members(alloc.Ms, NULL, NULL, alloc.Save);
	}

	preparse_union(
		p: parser::Parser &,
		out: parser::Union \,
		name: Identifier,
		template: parser::TokenSpan) VOID
	{
		out->Name := name;
		out->File := p.File;
		out->Templates := template;
		out->DefaultField := -1;
		out->ValueOfField := -1;
		out->TruthyFields := 0;

		alloc ::= alloc_members(&out->Members, NULL, NULL, FALSE);

		p.expect(:braceOpen);

		_: parser::Trace(&p, "union");


		FOR(field_idx ::= 0; !p.match(0, :braceClose); field_idx++)
		{
			at ::= p.progress();
			IF(p.consume(:asterisk))
			{
				IF(out->DefaultField != -1)
					p.fail_before("Only one field can be tagged '*'");
				out->DefaultField := field_idx;
			}

			IF(p.consume(:exclamationMark))
			{
				IF(out->ValueOfField != -1)
					p.fail_before("Only one field can be tagged '!'");
				out->ValueOfField := field_idx;
			}

			out->TruthyFields |= U8 BOOL p.consume(:questionMark) << field_idx;

			ident ::= p.expect(:identifier).Identifier;
			name ::= ident.Global;
			IF(p.consume(:semicolon))
				CONTINUE; // TODO: check, this seems to be ignoring symbolic fields entirely.

			p.expect(:colon);
			type_entry ::= mempool::[parser::UnionField]alloc_unhashed_t();
			type_start ::= p.progress();
			p.skip_nesting_until(:semicolon);
			*type_entry.(0) := :Preparse(type_token_span(type_start, p));
			p.expect(:semicolon);

			decl_name ::= local_to_decl_name(ident);

			entry ::= alloc.Ms->ensure(decl_name);
			entry->set_value(name, at, p, (:public, :UnionField(type_entry.(1))));
		}
		p.expect(:braceClose);

		shrink_members(alloc.Ms, NULL, NULL, alloc.Save);
	}

	preparse_mask(p: parser::Parser &, out: parser::Mask \, name: Identifier) VOID
	{
		out->Name := name;
		out->File := p.File;

		_: parser::Trace(&p, "mask");

		p.expect(:braceOpen);

		alloc ::= alloc_members(&out->Members, &out->Ops, NULL, FALSE);
		vis: Visibility := :public;
		WHILE(!p.consume(:braceClose))
			preparse_member(p, alloc.Ms, NULL, &out->Ops, NULL, :none, &vis, FALSE,
				Members::FLAGS(:Functions));
		shrink_members(alloc.Ms, &out->Ops, NULL, alloc.Save);
	}

	preparse_function(
		p: parser::Parser &,
		out: parser::Function \,
		name: Identifier,
		template: parser::TokenSpan #&) VOID --
	{
		_: parser::Trace(&p, "function");

		args ::= preparse_function_internal(p, out, name, template);
		(out->BodyType, out->Body) := skip_function_body(p, args);
	}

	preparse_function_internal(
		p: parser::Parser &,
		out: parser::Function \,
		name: Identifier,
		template: parser::TokenSpan #&) parser::ArgsID
	{
		out->Name := name;
		out->File := p.File;
		out->Templates := :Preparse(template);

		p.expect(:parentheseOpen);
		args_start ::= p.progress();
		p.skip_until_nesting_ends();
		args ::= args_token_span(args_start, p);
		p.expect(:parentheseClose);
		out->Args := :Preparse(args);

		out->Return.Preparse := skip_function_return_type(p, args);

		= args;
	}

	preparse_symbolic_constant(p: parser::Parser &, delim: tok::Type) parser::DefinitionSymbolConstant
	{
		ret: parser::DefinitionSymbolConstant (NOINIT);

		p.expect(:colon);
		IF[name](pl ::= p.payload_consume(:identifier))
		{
			ret.Name := :Identifier(local_to_decl_name(pl->Identifier));
		} ELSE
		{
			STATIC specials: {tok::Type, parser::SpecialName}#[?](
				:less: :less,
				:lessGreater: :lessGreater,
				:greater: :greater,
				:exclamationMark: :exclamationMark,
				:questionMark: :questionMark);
			FOR(specials)
				IF(p.consume(IT.(0)))
				{
					ret.Name := :Special(IT.(1));
					BREAK [name];
				}

			p.fail("Expected symbolic constant name");
		}

		IF(p.consume(:dot))
		{
			tpl_start ::= p.progress();
			p.skip_nesting_until(delim);
			ret.Template := todo_token_span(tpl_start, p);
		} ELSE
		{
			ret.Template := NULL;
			IF!(p.match(0, delim))
				p.fail("Expected punctuation: ", std::str::enum(delim));
		}

		= ret;
	}

	preparse_global_variable(p: parser::Parser &, out: parser::GlobalVariable \, name: Identifier) VOID
	{
		_: parser::Trace(&p, "global variable");

		out->Name := name;
		p.expect(:colon);

		alignment: parser::ExpressionID;
		IF(p.consume(:at))
		{
			p.expect(:parentheseOpen);
			align_start ::= p.progress();
			p.skip_until_nesting_ends();
			alignment := expression_token_span(align_start, p);
			p.expect(:parentheseClose);
		}
		out->Alignment := alignment;

		type_start ::= p.progress();
		// If the type is a function pointer.
		IF(p.match(0, :parentheseOpen))
			p.skip_nesting(); // Skip the function signature.

		after_type ::= p.skip_nesting_until(:colonEqual, :parentheseOpen, :semicolon);
		out->Type.Preparse := type_token_span(type_start, p);

		p.next_if(after_type == :colonEqual);

		v_start ::= p.progress();
		p.skip_nesting_until(:semicolon);
		out->Initialiser := expression_token_span(v_start, p);

		p.expect(:semicolon);
	}

	preparse_typedef(
		p: parser::Parser &,
		out: parser::Typedef \,
		name: Identifier,
		template: parser::TokenSpan) VOID
	{
		_: parser::Trace(&p, "typedef");

		p.expect(:colonEqual);

		type_start ::= p.progress();
		p.skip_nesting_until(:semicolon);
		type ::= type_token_span(type_start, p);

		p.next();

		out->Type := :Preparse(type);
		out->Name := name;
		out->Templates := template;
		out->File := p.File;
	}

	ENUM PreparsedMember {
		Function,
		StaticFunction,
		Field,
		Class,
		Rawtype,
		Union,
		Typedef,
		Enum,
		Constructor,
		Destructor
	}

	global_to_decl_name(name_global: rlc::Identifier) rlc::GlobalDeclIdentifier --
	{
		count: U2 := ident::GlobalDeclCount;
		dedup_id: U2 * := &ident::GlobalDeclsLut[name_global.V];
		old ::= *dedup_id;
		fresh ::= old == 0;
		new ::= fresh ?? count : old;
		count += fresh;
		*dedup_id := new;
		ident::GlobalDeclCount := count;
		= new;
	}

	local_to_decl_name(
		name: tok::IdPayload) rlc::FileDeclIdentifier --
	{
		decl_count: U2 * := &LocalDecls;
		dedup_id: U2 * := &LocalDeclLut[name.FileLocal.V].V;

		old ::= *dedup_id;
		count ::= *decl_count;
		fresh ::= old == 0;
		new ::= fresh ?? count : old;
		count += fresh;
		*decl_count := count;
		*dedup_id := new;

		GlobalToLocalDeclLut[name.Global.V] := new;

		= new;
	}

	IsInMember: U4;

	preparse_member(
		p: parser::Parser &,
		scope: parser::Members \ #,
		ctors: parser::Constructors \ #,
		ops: parser::Operators * #,
		template: parser::TokenSpan,
		attr: parser::ParsedMemberAttr,
		vis: Visibility \,
		novis: BOOL, // visibility modifiers forbidden?
		allowed: U4) VOID
	{
		// member classes, functions, fields, ctors, etc.. Only register them by name (except for member classes etc., which also declare public fields. They also should be parsed. But no function bodies or anything. Also do not parse the types of variables.

		++IsInMember;
		old_ms ::= Ms;
		Ms := scope->Id;

		TRY SWITCH(p.type())
		{
		:identifier: {
			at ::= p.progress();
			ident ::= p.payload().Identifier;
			name ::= ident.Global;
			name_local ::= ident.FileLocal;
			name_local_decl ::= local_to_decl_name(ident);

			p.next();

			entry ::= scope->ensure(name_local_decl);
			start ::= p.progress();

			SWITCH(p.type())
			{
			:parentheseOpen: {
				fn: parser::Function *;// (NOINIT);
				IF(attr == :static)
				{
					sfn ::= mempool::[parser::Function]alloc_unhashed_t();
					fn := sfn.(0);

					entry->set_value(name, at, p, (*vis, :StaticMemberFunction(sfn.(1))));
				} ELSE
				{
					mfn ::= mempool::[parser::MemberFunction]alloc_unhashed_t();
					fn := &mfn.(0)->Fn;
					mfn.(0)->Abstractness := :none;

					entry->set_value(name, at, p, (*vis, :MemberFunction(mfn.(1))));
				}
				preparse_function(p, fn, name, template);
			}
			:braceOpen: {
				IF(attr) p.fail_pos(at, "must not have an attribute");

				class ::= mempool::[parser::Class]alloc_unhashed_t();
				preparse_class(p, class.(0), name, template);
				entry->set_nonvalue(name, at, p, (*vis, :Class(class.(1)), class.(0)->Members));
			}
			:colon: {
				IF(attr == :maybeIsolated) p.fail("must not have #? attribute");
				IF(template) p.fail("Variables cannot be templated");

				p.next();

				alignment: parser::ExpressionID;
				IF(p.consume(:at))
				{
					p.expect(:parentheseOpen);
					align_start ::= p.progress();
					p.skip_until_nesting_ends();
					alignment := expression_token_span(align_start, p);
					p.expect(:parentheseClose);
				}

				type_start ::= p.progress();
				IF(p.match(0, :parentheseOpen))
					p.skip_parentheses();
				p.skip_nesting_until(:parentheseOpen, :semicolon, :colonEqual);
				type_span ::= type_token_span(type_start, p);

				IF(attr == :static)
				{
					field ::= mempool::[parser::GlobalVariable]alloc_unhashed_t();
					field.(0)->Name := name;
					field.(0)->Alignment := alignment;
					field.(0)->Type := :Preparse(type_span);

					p.consume(:colonEqual);
					start_init ::= p.progress();
					p.skip_nesting_until(:semicolon);
					field.(0)->Initialiser := expression_token_span(start_init, p);

					entry->set_value(name, at, p, (*vis, :StaticField(field.(1))));
				} ELSE
				{
					field ::= mempool::[parser::Field]alloc_unhashed_t();
					field.(0)->Name := name;
					field.(0)->Location := p.at_pos(at);
					field.(0)->Alignment := alignment;
					field.(0)->Isolated := attr == :isolated;
					field.(0)->Index := scope->Fields++;
					field.(0)->Type := :Preparse(type_span);

					entry->set_value(name, at, p, (*vis, :Field(field.(1))));
				}

				p.expect(:semicolon);
			}
			:semicolon: // Name; fields.
			{
				IF(attr == :maybeIsolated) p.fail("must not have #? attribute");
				IF(template) p.fail("Variables cannot be templated");

				type_span ::= type_token_span(at, p);

				IF(attr == :static)
				{
					field ::= mempool::[parser::GlobalVariable]alloc_unhashed_t();
					field.(0)->Name := name;
					field.(0)->Alignment := NULL;
					field.(0)->Type := :Preparse(type_span);

					field.(0)->Initialiser := NULL;

					entry->set_value(name, at, p, (*vis, :StaticField(field.(1))));
				} ELSE
				{
					field ::= mempool::[parser::Field]alloc_unhashed_t();
					field.(0)->Name := name;
					field.(0)->Location := p.at_pos(at);
					field.(0)->Alignment := NULL;
					field.(0)->Isolated := attr == :isolated;
					field.(0)->Index := scope->Fields++;
					field.(0)->Type := :Preparse(type_span);

					entry->set_value(name, at, p, (*vis, :Field(field.(1))));
				}

				p.expect(:semicolon);
			}
			:virtual, :abstract, :final:
			{
				IF(attr) p.fail("must not have an attribute");

				class ::= mempool::[parser::Class]alloc_unhashed_t();
				preparse_class(p, class.(0), name, template);
				entry->set_nonvalue(name, at, p, (*vis, :Class(class.(1)), class.(0)->Members));
			}
			:minusGreater:
			{
				IF(attr) p.fail("must not have an attribute");

				class ::= mempool::[parser::Class]alloc_unhashed_t();
				preparse_class(p, class.(0), name, template);
				entry->set_nonvalue(name, at, p, (*vis, :Class(class.(1)), class.(0)->Members));
			}
			}
		}
		:parentheseOpen: {
			IF(attr) p.fail("must not have an attribute");

			at ::= p.progress();

			rawtype ::= mempool::[parser::Rawtype]alloc_unhashed_t();
			lname ::= preparse_rawtype(p, rawtype.(0), template);
			gname ::= rawtype.(0)->Name;
			entry ::= scope->ensure(local_to_decl_name((gname, lname)));
			entry->set_nonvalue(gname, at, p, (*vis, :Rawtype(rawtype.(1)), rawtype.(0)->Members));
		}
		:bracketOpen: {
			IF(template) p.fail("already had a template declaration");
			IF(attr) p.fail("templates must come before the attribute");

			start ::= p.progress();
			p.skip_nesting();
			tpl ::= todo_token_span(start, p);
			IF(##tpl == 2) tpl := NULL;
			preparse_member(p, scope, ctors, ops, tpl, attr, vis, novis, allowed);
		}
		:colon: { // :named{} ctor
			IF(attr) p.fail("must not have an attribute");

			at ::= p.progress();

			sym ::= preparse_symbolic_constant(p, :braceOpen);
			p.expect(:braceOpen);
			args_start ::= p.progress();
			p.skip_until_nesting_ends();
			args ::= args_token_span(args_start, p);
			p.expect(:braceClose);

			rest_start ::= p.progress();
			p.skip_nesting_until(:semicolon, :braceOpen);
			rest ::= todo_token_span(rest_start, p);

			body_start ::= p.progress();
			p.skip_nesting_until_after(:semicolon, :braceClose);
			body ::= body_token_span(body_start, p, args);

			ctors->register_named_ctor(sym, args, rest, template, at, p);
		}
		:braceOpen: { // {} ctor
			IF(attr) p.fail("must not have an attribute");

			at ::= p.progress(); p.next();

			special: parser::SpecialCtors (BARE);

			isCustom ::= FALSE;
			custom_args: parser::ArgsID;
			special_arg_name: FileLocalIdentifier;

			mask ::= tok::Type::FLAGS(:bare, :null);
			kw ::= p.type();
			IF((U4 kw < 64) && mask & 1 << U1 kw)
			{
				p.next();
				// (.REF A): = index of the bit in the sequence.
				special := > POPCNT (mask & (1 << U1 kw -1));
			} ELSE IF(p.consume(:tripleDot))
			{
				special := :Structure;
			} ELSE IF(p.consume(:doubleAmp))
			{
				IF(v ::= p.payload_consume(:identifier))
					special_arg_name := v->Identifier.FileLocal;
				special := :Move;
			} ELSE IF(p.consume_2(:hash, :amp))
			{
				IF(v ::= p.payload_consume(:identifier))
					special_arg_name := v->Identifier.FileLocal;
				special := :Copy;
			} ELSE IF(p.match(0, :braceClose))
			{
				special := :Default;
			} ELSE {
				args_start ::= p.progress();
				p.skip_nesting_until(:braceClose);
				custom_args := args_token_span(args_start, p);
				isCustom := TRUE;
			}

			IF(!isCustom && template)
				p.fail_pos(at, std::str::enum(special), " constructors cannot be templated");

			p.expect(:braceClose);
			rest_start ::= p.progress();
			p.skip_nesting_until(:semicolon, :braceOpen);
			rest ::= todo_token_span(rest_start, p);

			body_start ::= p.progress();
			p.skip_nesting_until_after(:semicolon, :braceClose);
			IF(isCustom)
			{
				body ::= body_token_span(body_start, p, custom_args);
				ctors->register_custom_ctor(custom_args, rest, body, template, at, p);
			}
			ELSE
			{
				body ::= special_ctor_body_token_span(body_start, p, special_arg_name);
				ctors->register_special_ctor(special, rest, body, at, p);
			}
		}
		:hash: {
			IF(attr) p.fail();
			p.next();

			IF(p.consume(:questionMark))
				attr := :maybeIsolated;
			ELSE
				attr := :isolated;

			preparse_member(p, scope, ctors, ops, template, attr, vis, novis, allowed);
		}
		:enum: {
			IF(attr) p.fail("must not have an attribute");
			IF(template) p.fail("Enums cannot be templated");

			at ::= p.progress();
			p.next();

			ident ::= p.expect(:identifier).Identifier;
			global_name ::= ident.Global;
			decl_name ::= local_to_decl_name(ident);
			entry ::= scope->ensure(decl_name);
			def ::= mempool::[parser::Enum]alloc_unhashed_t();
			entry->set_nonvalue(global_name, at, p, (*vis, :Enum(def.(1)), def.(0)->Members));
			preparse_enum(p, def.(0), global_name);
		}
		:mask: {
			IF(attr) p.fail("must not have an attribute");

			at ::= p.progress();
			p.next();

			ident ::= p.expect(:identifier).Identifier;
			global_name ::= ident.Global;
			decl_name ::= local_to_decl_name(ident);
			entry ::= scope->ensure(decl_name);
			def ::= mempool::[parser::Mask]alloc_unhashed_t();
			entry->set_nonvalue(global_name, at, p, (*vis, :Mask(def.(1)), def.(0)->Members));
			preparse_mask(p, def.(0), global_name);
		}
		:union: {
			IF(attr) p.fail("must not have an attribute");

			at ::= p.progress();
			p.next();

			ident ::= p.expect(:identifier).Identifier;
			global_name ::= ident.Global;
			decl_name ::= local_to_decl_name(ident);
			entry ::= scope->ensure(decl_name);
			def ::= mempool::[parser::Union]alloc_unhashed_t();
			entry->set_nonvalue(global_name, at, p, (*vis, :Union(def.(1)), def.(0)->Members));
			preparse_union(p, def.(0), global_name, template);
		}
		:destructor: {
			IF(template) p.fail("Destructors cannot be templated");
			IF(attr) p.fail("must not have an attribute");

			IF(ctors->Destructor)
				p.fail("redefinition of destructor");

			at ::= p.progress();
			p.next();

			inline ::= p.consume(:doubleMinus) || p.consume(:inline);

			body_start ::= p.progress();
			p.skip_braces();
			body ::= body_token_span(body_start, p, NULL);

			ctors->Destructor := :a( p.at_pos(at), inline, body );
		}
		:public, :protected, :private: {
			IF(novis) p.fail("No visibility specifier allowed here");
			t ::= p.type();
			p.next();
			new_vis: Visibility := :public;
			new_vis := t == :private ?? Visibility::private : new_vis;
			new_vis := t == :protected ?? Visibility::protected : new_vis;
			IF(p.consume(:colon))
				*vis := new_vis;
			ELSE { vis := &new_vis; novis := TRUE; }

			preparse_member(p, scope, ctors, ops, template, attr, vis, novis, allowed);
		}
		:static: {
			IF(attr != :none) p.fail("duplicate attribute");
			attr := :static;
			p.next();

			preparse_member(p, scope, ctors, ops, template, attr, vis, novis, allowed);
		}
		:abstract, :override, :final, :virtual: {
			IF(attr == :static) p.fail("cannot have abstractness on a static member");
			at ::= p.progress();
			abst ::= extract_abstractness(p);
			ident ::= p.expect(:identifier).Identifier;
			name ::= ident.Global;
			name_decl ::= local_to_decl_name(ident);

			out ::= mempool::[parser::MemberFunction]alloc_unhashed_t();
			fn ::= &out.(0)->Fn;
			out.(0)->Abstractness := abst;

			args ::= preparse_function_internal(p, fn, name, template);
			IF(abst == :abstract)
			{
				p.expect(:semicolon);
				fn->BodyType := :none;
			} ELSE
			{
				(fn->BodyType, fn->Body) := skip_function_body(p, args);
			}

			entry ::= scope->ensure(name_decl);
			entry->set_value(name, at, p, (*vis, :MemberFunction(out.(1))));
		}
		:type: {
			IF(attr) p.fail("must not have an attribute");

			at ::= p.progress(); p.next();
			ident ::= p.expect(:identifier).Identifier;
			global_name ::= ident.Global;
			decl_name ::= local_to_decl_name(ident);

			entry ::= scope->ensure(decl_name);
			start ::= p.progress();

			def ::= mempool::[parser::Typedef]alloc_unhashed_t();
			def_p ::= def.(0);

			preparse_typedef(p, def_p, global_name, template);
			entry->set_nonvalue(global_name, at, p, (*vis, :Typedef(def.(1)), NULL));
		}
		:this: {
			IF!(ops) p.fail("it is illegal to define operators here");

			p.next();
			at ::= p.progress();

			// op: Operator;
			t ::= p.type();
			IF(t ::= p.consume_class(:PostfixOp))
			{
				op ::= parser::postfixOpsFromPostfixTok[t];
				preparse_postfix_operator(p, at, &ops->Postfix, op, template, attr);
			} ELSE IF(t ::= p.consume_class(:PrefixOrPostfixOp))
			{
				op ::= parser::postfixOpsFromPrefixTok[t];
				preparse_postfix_operator(p, at, &ops->Postfix, op, template, attr);
			} ELSE IF(t ::= p.consume_class(:BinaryOp))
			{
				op ::= parser::binOpsFromBinaryTok[t];
				preparse_binary_operator(p, at, &ops->Binary, op, template, attr);
			} ELSE IF(t ::= p.consume_class(:PrefixOrBinaryOp))
			{
				op ::= parser::binOpsFromPrefixTok[t];
				preparse_binary_operator(p, at, &ops->Binary, op, template, attr);
			} ELSE IF(t ::= p.consume_class(:AssignmentOp))
			{
				IF(attr != :none)
					p.fail_pos(at, "assignments are not possible on constant objects");
				op ::= parser::binOpsFromAssignmentTok[t];
				preparse_binary_operator(p, at, &ops->Binary, op, template, attr);
			} ELSE IF(t ::= p.match(0, :doubleQuestionMark)) {
				p.fail("cannot overload conditional operator");
			} ELSE IF(p.consume(:parentheseOpen))
			{
				IF(ops->HasSpecial & parser::SpecialOperator::FLAGS(:call))
					p.fail("Re-definition of call operator");
				ops->HasSpecial |= parser::SpecialOperator::FLAGS(:call);

				ops->Call.Attr := attr;
				ops->Call.Template := template;

				args_start ::= p.progress();
				p.skip_until_nesting_ends();
				args ::= args_token_span(args_start, p);
				ops->Call.Args := :Preparse(args);
				p.expect(:parentheseClose);

				ops->Call.Rest.Preparse := skip_function_return_type(p, args);
				(ops->Call.BodyType, ops->Call.Body) := skip_function_body(p, args);
			} ELSE IF(p.consume(:bracketOpen))
			{
				IF(ops->HasSpecial & parser::SpecialOperator::FLAGS(:subscript))
					p.fail("Re-definition of subscript operator");
				ops->HasSpecial |= parser::SpecialOperator::FLAGS(:subscript);

				ops->Subscript.Attr := attr;
				ops->Subscript.Template := template;

				args_start ::= p.progress();
				p.skip_until_nesting_ends();
				args ::= args_token_span(args_start, p);
				p.expect_s(:Punctuation(:bracketClose));

				ret_type ::= skip_function_return_type(p, args);
				body ::= skip_function_body(p, args);

				operator: parser::PreparsedBinaryOperator(
					attr,
					template,
					:Preparse(args),
					:Preparse(ret_type),
					body.(0),
					body.(1));

				// \parseBinaryOp
				ops->Subscript := operator;
			} ELSE {
				p.fail("expected postfix or binary operator");
			}
		}
		:PrefixOp:
		{
			IF!(ops) p.fail("cannot overload operators here");

			op ::= parser::prefixOpsFromPrefixTok[p.stype().PrefixOp];
			at ::= p.progress();
			p.next();

			preparse_prefix_operator(p, at, &ops->Prefix, op, template, attr);
		}
		:PrefixOrBinaryOp: {
			IF!(ops) p.fail("cannot overload operators here");

			op ::= parser::prefixOpsFromBinaryTok[p.stype().PrefixOrBinaryOp];
			at ::= p.progress();
			p.next();

			preparse_prefix_operator(p, at, &ops->Prefix, op, template, attr);
		}
		:PrefixOrPostfixOp: {
			IF!(ops) p.fail("cannot overload operators here");

			op ::= parser::prefixOpsFromPostfixTok[p.stype().PrefixOrPostfixOp];
			at ::= p.progress();
			p.next();

			preparse_prefix_operator(p, at, &ops->Prefix, op, template, attr);
		}
		:BinaryOp:
		{
			SWITCH(p.stype().BinaryOp)
			{
			:less: // <T> conversion operator
			{
				IF!(ops) p.fail("no conversion operators allowed");
				IF(ops->HasSpecial & parser::SpecialOperator::FLAGS(:conversion))
					p.fail("already has a conversion operator");
				ops->HasSpecial |= parser::SpecialOperator::FLAGS(:conversion);

				p.next(); // <
				type_start ::= p.progress();
				WHILE(!p.match_s(0, :BinaryOp(:greater)))
					p.next();
				ops->Conversion.Type := :Preparse(type_token_span(type_start, p));

				p.next(); // >

				ops->Conversion.Inline
					:= p.consume_s(:PrefixOrPostfixOp(:doubleMinus))
					|| p.consume_s(:AuxKeyword(:inline));

				p.skip_nesting_until(:braceOpen, :semicolon, :colonEqual);
				(ops->Conversion.BodyType, ops->Conversion.Body) := skip_function_body(p, NULL);
			}
			}
		}
		} CATCH(err: CHAR#*) {
			os::term::PrintLine_v(:style(:normal, :red), std::str::c(err[]));
			p.fail("expected member");
		}

		--IsInMember;
		Ms := old_ms;
	}

	preparse_prefix_operator(
		p: parser::Parser &,
		at: U4,
		ops: parser::PrefixOperators \,
		op: parser::PrefixOperator,
		template: parser::TokenSpan #&,
		attr: parser::ParsedMemberAttr) VOID
	{
		IF(attr == :static) p.fail("cannot have static operators");
		IF!(op) p.fail_pos(at, "this operator is forbidden to overload");

		p.expect_s(:AuxKeyword(:this));
		ret_type ::= skip_function_return_type(p, NULL);
		body ::= skip_function_body(p, NULL);

		entry: parser::PreparsedPrefixOperator(
			attr,
			template,
			:Preparse(ret_type),
			body.(0),
			body.(1));
		ops->register(op, entry, at, p);
	}

	preparse_postfix_operator(
		p: parser::Parser &,
		at: U4,
		ops: parser::PostfixOperators \,
		op: parser::PostfixOperator,
		template: parser::TokenSpan #&,
		attr: parser::ParsedMemberAttr) VOID
	{
		IF(attr == :static) p.fail("cannot have static operators");
		IF!(op) p.fail_pos(at, "this operator is forbidden to overload");

		ret_type ::= skip_function_return_type(p, NULL);
		body ::= skip_function_body(p, NULL);

		entry: parser::PreparsedPostfixOperator(
			attr,
			template,
			:Preparse(ret_type),
			body.(0),
			body.(1));
		ops->register(op, entry, at, p);
	}

	preparse_binary_operator(
		p: parser::Parser &,
		at: U4,
		ops: parser::BinaryOperators \,
		op: parser::BinaryOperator,
		template: parser::TokenSpan #&,
		attr: parser::ParsedMemberAttr) VOID
	{
		IF!(op) p.fail_pos(at, "this operator is forbidden to overload");

		name: FileLocalIdentifier;
		p.expect_s(:Punctuation(:parentheseOpen));
		IF(p.match_ps(:Identifier, :Punctuation(:colon)))
		{
			name := p.payload().Identifier.FileLocal;
			p.next2();
		}

		args_start ::= p.progress();
		p.skip_until_nesting_ends();
		args ::= args_token_span(args_start, p);
		p.expect_s(:Punctuation(:parentheseClose));

		ret_type ::= skip_function_return_type(p, args);
		body ::= skip_function_body(p, args);

		operator: parser::PreparsedBinaryOperator(
			attr,
			template,
			:Preparse(args),
			:Preparse(ret_type),
			body.(0),
			body.(1));
		ops->register(op, operator, at, p);
	}

	skip_function_return_type(p: parser::Parser &, args: parser::ArgsID) parser::RestID {
		start ::= p.progress();
		IF(p.match_s(0, :Punctuation(:braceOpen)))
			p.skip_braces();
		p.skip_nesting_until(:braceOpen, :semicolon, :colonEqual);
		= return_token_span(start, p, args);
	}

	skip_function_body(p: parser::Parser &, args: parser::ArgsID) {parser::BodyType, parser::BodyID}
	{
		punct ::= <U8>(1) << <U1>(p.stype().Punctuation);
		flags ::= tok::Punctuation::FLAGS(:colonEqual, :semicolon, :braceOpen);
		idx ::= POPCNT ((punct-1) & flags);
		type: parser::BodyType := >idx;

		body_start ::= p.progress() +1; // skip the first token of the body in the span.

		p.skip_nesting_until_after(:braceClose, :semicolon); // skip body.
		span ::= body_token_span(body_start, p, args);

		= (type, span);
	}
}