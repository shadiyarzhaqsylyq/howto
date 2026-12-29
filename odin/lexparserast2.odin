package main

import "core:fmt"

/* ========================================================================= *
 * 1. LEXER (TOKENIZER)
 * ========================================================================= */

TokenType :: enum u8 {
	EOF = 0,
	CREATE,
	TABLE,
	INT,
	VARCHAR,
	PRIMARY,
	KEY,
	IDENTIFIER,
	NUMBER,
	LPAREN,     // (
	RPAREN,     // )
	COMMA,      // ,
	SEMICOLON,  // ;
	ERROR,
}

Token :: struct {
	type: TokenType,
	text: string,
}

Lexer :: struct {
	source: string,
	cursor: int,
}

CHAR_SPACE       :: u8(1 << 0)
CHAR_DIGIT       :: u8(1 << 1)
CHAR_IDENT_START :: u8(1 << 2)
CHAR_IDENT_CONT  :: u8(1 << 3)

@(rodata)
CHAR_TABLE := [256]u8{
	'\t'..='\r' = CHAR_SPACE,
	' '         = CHAR_SPACE,
	'0'..='9'   = CHAR_DIGIT | CHAR_IDENT_CONT,
	'A'..='Z'   = CHAR_IDENT_START | CHAR_IDENT_CONT,
	'_'         = CHAR_IDENT_START | CHAR_IDENT_CONT,
	'a'..='z'   = CHAR_IDENT_START | CHAR_IDENT_CONT,
}

lexer_init :: proc(lexer: ^Lexer, source: string) {
	lexer.source = source
	lexer.cursor = 0
}

// Only valid when `a` consists of [A-Za-z0-9_] and `lower_b` is lowercase ASCII [a-z].
ascii_eq_lower :: #force_inline proc(a: string, lower_b: string) -> bool #no_bounds_check {
	if len(a) != len(lower_b) do return false
	for i in 0 ..< len(lower_b) {
		if (a[i] | 0x20) != lower_b[i] do return false
	}
	return true
}

check_keyword_or_ident :: #force_inline proc(text: string) -> TokenType {
	switch len(text) {
	case 3:
		if ascii_eq_lower(text, "int") do return .INT
		if ascii_eq_lower(text, "key") do return .KEY
	case 5:
		if ascii_eq_lower(text, "table") do return .TABLE
	case 6:
		if ascii_eq_lower(text, "create") do return .CREATE
	case 7:
		if ascii_eq_lower(text, "varchar") do return .VARCHAR
		if ascii_eq_lower(text, "primary") do return .PRIMARY
	}
	return .IDENTIFIER
}

lexer_next_token :: proc(lexer: ^Lexer) -> Token #no_bounds_check {
	src := lexer.source
	n   := len(src)
	pos := lexer.cursor

	for pos < n && (CHAR_TABLE[src[pos]] & CHAR_SPACE) != 0 {
		pos += 1
	}

	if pos >= n {
		lexer.cursor = pos
		return Token{type = .EOF}
	}

	start := pos
	c := src[pos]
	pos += 1

	switch c {
	case '(':
		lexer.cursor = pos
		return Token{type = .LPAREN, text = src[start:pos]}
	case ')':
		lexer.cursor = pos
		return Token{type = .RPAREN, text = src[start:pos]}
	case ',':
		lexer.cursor = pos
		return Token{type = .COMMA, text = src[start:pos]}
	case ';':
		lexer.cursor = pos
		return Token{type = .SEMICOLON, text = src[start:pos]}
	}

	flags := CHAR_TABLE[c]

	if (flags & CHAR_DIGIT) != 0 {
		for pos < n && (CHAR_TABLE[src[pos]] & CHAR_DIGIT) != 0 {
			pos += 1
		}
		lexer.cursor = pos
		return Token{type = .NUMBER, text = src[start:pos]}
	}

	if (flags & CHAR_IDENT_START) != 0 {
		for pos < n && (CHAR_TABLE[src[pos]] & CHAR_IDENT_CONT) != 0 {
			pos += 1
		}
		lexer.cursor = pos
		text := src[start:pos]
		return Token{type = check_keyword_or_ident(text), text = text}
	}

	lexer.cursor = pos
	return Token{type = .ERROR, text = src[start:pos]}
}

/* ========================================================================= *
 * 2. ABSTRACT SYNTAX TREE (AST) DEFINITIONS
 * ========================================================================= */

DataType :: enum u8 {
	INT,
	VARCHAR,
}

// 24 bytes total (down from 40 bytes)
ColumnDef :: struct {
	name:           string,
	varchar_length: i32,
	type:           DataType,
	is_primary_key: bool,
}

CreateTableStmt :: struct {
	table_name: string,
	columns:    [dynamic]ColumnDef,
}

/* ========================================================================= *
 * 3. RECURSIVE DESCENT PARSER (LL(1))
 * ========================================================================= */

Parser :: struct {
	lexer:   ^Lexer,
	current: Token,
}

parser_init :: proc(parser: ^Parser, lexer: ^Lexer) {
	parser.lexer = lexer
	parser.current = lexer_next_token(lexer)
}

parser_advance :: #force_inline proc(parser: ^Parser) {
	parser.current = lexer_next_token(parser.lexer)
}

parser_match :: #force_inline proc(parser: ^Parser, type: TokenType) -> bool {
	if parser.current.type == type {
		parser_advance(parser)
		return true
	}
	return false
}

parser_expect :: #force_inline proc(parser: ^Parser, type: TokenType, err_msg: string) -> bool {
	if parser.current.type == type {
		parser_advance(parser)
		return true
	}
	fmt.eprintf("Syntax Error: %s. Got '%s'\n", err_msg, parser.current.text)
	return false
}

parse_uint_fast :: #force_inline proc(s: string) -> (val: i32, ok: bool) #no_bounds_check {
	if len(s) == 0 do return 0, false
	v: i64 = 0
	for i in 0 ..< len(s) {
		v = v * 10 + i64(s[i] - '0')
		if v > i64(max(i32)) do return 0, false
	}
	return i32(v), true
}

parse_identifier :: #force_inline proc(parser: ^Parser) -> (string, bool) {
	t := parser.current.type
	if t == .IDENTIFIER || t == .TABLE || t == .KEY {
		id := parser.current.text // Zero-copy slice into source
		parser_advance(parser)
		return id, true
	}
	fmt.eprintf("Syntax Error: Expected identifier, got '%s'\n", parser.current.text)
	return "", false
}

parse_column_def :: proc(parser: ^Parser) -> (col: ColumnDef, ok: bool) {
	col.name, ok = parse_identifier(parser)
	if !ok do return col, false

	col.varchar_length = 255

	if parser_match(parser, .INT) {
		col.type = .INT
	} else if parser_match(parser, .VARCHAR) {
		col.type = .VARCHAR
		if parser_match(parser, .LPAREN) {
			if parser.current.type == .NUMBER {
				val, parse_ok := parse_uint_fast(parser.current.text)
				if !parse_ok {
					fmt.eprintf("Syntax Error: Invalid VARCHAR length '%s'\n", parser.current.text)
					return col, false
				}
				col.varchar_length = val
				parser_advance(parser)
			} else {
				fmt.eprintf("Syntax Error: Expected number inside VARCHAR(...)\n")
				return col, false
			}
			if !parser_expect(parser, .RPAREN, "Expected ')' after VARCHAR length") {
				return col, false
			}
		}
	} else {
		fmt.eprintf("Syntax Error: Expected data type for column '%s'\n", col.name)
		return col, false
	}

	if parser_match(parser, .PRIMARY) {
		if !parser_expect(parser, .KEY, "Expected 'KEY' after 'PRIMARY'") {
			return col, false
		}
		col.is_primary_key = true
	}

	return col, true
}

parse_create_table :: proc(parser: ^Parser, allocator := context.allocator) -> (stmt: CreateTableStmt, ok: bool) {
	if !parser_expect(parser, .CREATE, "Expected 'CREATE'") do return
	if !parser_expect(parser, .TABLE, "Expected 'TABLE'")   do return

	stmt.table_name, ok = parse_identifier(parser)
	if !ok do return

	if !parser_expect(parser, .LPAREN, "Expected '(' after table name") do return {}, false

	// Pre-allocate typical column capacity to avoid dynamic array resizes
	stmt.columns = make([dynamic]ColumnDef, 0, 8, allocator)

	for {
		col, col_ok := parse_column_def(parser)
		if !col_ok {
			delete(stmt.columns)
			return {}, false
		}
		append(&stmt.columns, col)
		if !parser_match(parser, .COMMA) do break
	}

	if !parser_expect(parser, .RPAREN, "Expected ')' after column list") {
		delete(stmt.columns)
		return {}, false
	}


	parser_match(parser, .SEMICOLON)
	if !parser_expect(parser, .EOF, "Unexpected input after statement") {
		delete(stmt.columns)
		return {}, false
	}
	return stmt, true
}

/* ========================================================================= *
 * 4. CLEANUP & DEBUG PRINTING
 * ========================================================================= */

free_create_table_stmt :: proc(stmt: ^CreateTableStmt) {
	delete(stmt.columns)
}

print_ast :: proc(stmt: ^CreateTableStmt) {
	fmt.println("CreateTableStmt:")
	fmt.printf("  Table Name: %s\n", stmt.table_name)
	fmt.printf("  Columns (%d):\n", len(stmt.columns))

	for col, idx in stmt.columns {
		type_str := col.type == .INT ? "INT" : "VARCHAR"
		pk_str   := col.is_primary_key ? "YES" : "NO"
		fmt.printf("    [%d] Name: %-8s | Type: %-7s | PrimaryKey: %s\n",
			idx + 1,
			col.name,
			type_str,
			pk_str,
		)
	}
}

/* ========================================================================= *
 * 5. MAIN
 * ========================================================================= */

main :: proc() {
	query := "CREATE TABLE table (id INT PRIMARY KEY, name VARCHAR, did VARCHAR, " +
		"dep VARCHAR, salary INT, city VARCHAR);"

	fmt.printf("Input Query:\n%s\n\n", query)

	lexer: Lexer
	lexer_init(&lexer, query)

	parser: Parser
	parser_init(&parser, &lexer)

	stmt, ok := parse_create_table(&parser)
	if ok {
		defer free_create_table_stmt(&stmt)
		fmt.println("AST successfully constructed:")
		print_ast(&stmt)
	} else {
		fmt.println("Failed to parse query.")
	}
}
