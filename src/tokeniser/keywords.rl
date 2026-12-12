::rlc::tok
{
	UNION KeywordStorage { Words: U8[2]; Chars: CHAR[16]; }

	Keyword { Text: KeywordStorage; Kw: tok::Type; {...}; }

	keyword_storage: {KeywordStorage, tok::Type}[
		U4 tok::Type::KEYWORDS_LAST+1 -
		U4 tok::Type::KEYWORDS_START] (NOINIT);
	keyword_lut:     {KeywordStorage, tok::Type}[#][26] (NOINIT);

	to_upper(x: CHAR) CHAR -- := (x >= 'a' && x <= 'z') ?? x - ('a' - 'A') : x;


	// keywords are the uppercase text version of their symbolic names.
	init_keyword_lut() VOID {
		keyword_lut := NULL;
		letter_keywords_total: U2[26] := 0; // count of keywords with the same starting letter.

		// Count keywords per starting letter.
		FOR(e ::= U4 tok::Type::KEYWORDS_START; e <= U4 tok::Type::KEYWORDS_LAST; e++)
		{
			name_str ::= <CHAR #*>(<tok::Type>(e));
			first ::= to_upper(name_str[0]) - 'A';
			letter_keywords_total[first] += 1;
		}

		// Divide the keyword storage array into chunks with the same starting letter.
		accum ::= 0;
		FOR(letter_keywords_total)
		{
			// Convert to starting indices.
			count ::= IT;
			start ::= accum;
			IT := start;
			accum += count;

			// Register keyword range.
			keyword_lut[IOTA] := keyword_storage[FROM start FOR count];
		}

		letter_keywords_total := 0;

		// Fill in the keywords.
		FOR(e ::= U4 tok::Type::KEYWORDS_START; e <= U4 tok::Type::KEYWORDS_LAST; e++)
		{
			name_str ::= <CHAR #*>(<tok::Type>(e));
			first ::= to_upper(name_str[0]) - 'A';

			len ::= std::str::len(name_str[]);
			ASSERT(len <= SIZEOF(KeywordStorage));

			idx ::= letter_keywords_total[first]++;
			storage ::= &keyword_storage[idx];
			storage->(0) := :Words(0);
			storage->(1) := <tok::Type>(e);

			FOR(len)
			{
				c ::= to_upper(name_str[IOTA]);
				storage->(0).Chars[IOTA] := c;
			}
		}
	}

	lookup_keyword(word0: U8, word1: U8, len2: BOOL, last_word_mask: U8) tok::Type -- {
		// TODO PERFORMANCE: beide worte reingeben, und die partial maske.
		// TODO PERFORMANCE: keyword_lut aufspalten? hash? Man könnte basierend auf anfangsbuchstabe und länge das machen.
		// TODO PERFORMANCE: copy loop rausschmeißen.
		// Theoretisch können wir auch hier zwei Funktionen benutzen, eine für <=8 länge, eine für >8, mit separaten tabellen.

		last_word_mask := (last_word_mask & 0x0101010101010101) * 255;
		mask0: U8 := last_word_mask;
		mask1: U8 := last_word_mask;
		mask0 |= MASK(len2);
		mask1 &= MASK(len2);

		a: U8 := word0 & mask0;
		b: U8 := word1 & mask1;

		type: tok::Type := :identifier;
		FOR(keyword_lut[<U1>(a) - 'A'])
		{
			mismatch: BOOL := (a ^ IT.(0).Words[0]) | (b ^ IT.(0).Words[1]);
			IF!(mismatch)
				= IT.(1);
		}

		= :identifier;
	}
}