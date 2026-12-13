# Reading and writing VOTables. The same two rows are written as TABLEDATA by hand and as
# BINARY and BINARY2 by the functions here, and must be read alike.

using AstroQuery: VOTable
using Base64: base64encode
using DataAPI: DataAPI
using Tables: Tables

tablexml(inside; kind = "results") = """
    <?xml version="1.0" encoding="UTF-8"?>
    <VOTABLE version="1.4" xmlns="http://www.ivoa.net/xml/VOTable/v1.3">
    <RESOURCE type="$kind"><TABLE name="t"><DESCRIPTION> Two rows </DESCRIPTION>
    $inside
    </TABLE></RESOURCE></VOTABLE>
    """

onetable(text) = only(VOTable.read(Vector{UInt8}(text)))

# What VOTable.read says is wrong with `text`, or nothing if it reads it.
function refusal(text)
    try
        VOTable.read(Vector{UInt8}(text))
    catch err
        err isa VOTable.FormatError || rethrow()
        return err.message
    end
    return nothing
end

const EVERYFIELD = """
    <FIELD name="b" datatype="boolean"/>
    <FIELD name="u" datatype="unsignedByte"><VALUES null="0"/></FIELD>
    <FIELD name="s" datatype="short"><VALUES null="-1"/></FIELD>
    <FIELD name="i" datatype="int"><VALUES null="-999"/></FIELD>
    <FIELD name="l" datatype="long" ucd="meta.id"><VALUES null="0"/></FIELD>
    <FIELD name="f" datatype="float"/>
    <FIELD name="d" datatype="double" unit="deg" ucd="pos.eq.ra" utype="stc:ra">
      <DESCRIPTION> Right ascension </DESCRIPTION></FIELD>
    <FIELD name="z" datatype="floatComplex"/>
    <FIELD name="w" datatype="doubleComplex"/>
    <FIELD name="c" datatype="char" arraysize="*"/>
    <FIELD name="h" datatype="char" arraysize="4"/>
    <FIELD name="g" datatype="unicodeChar" arraysize="8*"/>
    <FIELD name="o" datatype="char"/>
    <FIELD name="ds" datatype="double" arraysize="*"/>
    <FIELD name="iv" datatype="int" arraysize="3"><VALUES null="-1"/></FIELD>
    <FIELD name="m" datatype="double" arraysize="2x2"/>
    <FIELD name="names" datatype="char" arraysize="3x2"/>
    <FIELD name="many" datatype="char" arraysize="3x*"/>
    <FIELD name="bits" datatype="bit" arraysize="10"/>
    <FIELD name="one" datatype="bit"/>
    <FIELD name="flags" datatype="boolean" arraysize="*"/>
    """

const FIRSTROW = ["T", "255", "-2", "0x7", "9223372036854775807", "1.5", "-2.25", "1 2",
    "3.5 -4", "M 31 &lt;b&gt;", "abcd", "μ Cep", "x", "1.5 NaN 3", "1 -1 3", "1 2 3 4",
    "abcdef", "abcde", "10101 01010", "1", "T F ?"]
const EMPTYROW = [i == 3 ? "-1" : i == 4 ? "-999" : "" for i in eachindex(FIRSTROW)]

const EXPECTED = (b = true, u = 0xff, s = Int16(-2), i = Int32(7), l = typemax(Int64),
    f = 1.5f0, d = -2.25, z = 1.0f0 + 2.0f0im, w = 3.5 - 4.0im, c = "M 31 <b>", h = "abcd",
    g = "μ Cep", o = "x", ds = [1.5, NaN, 3.0], iv = [1, missing, 3], m = [1.0 3.0; 2.0 4.0],
    names = ["abc", "def"], many = ["abc", "de"], bits = Bool[1, 0, 1, 0, 1, 0, 1, 0, 1, 0],
    one = true, flags = [true, false, missing])

rowxml(cells) = "<TR>" * join("<TD>$c</TD>" for c in cells) * "</TR>"
const AS_TABLEDATA = tablexml(EVERYFIELD * "<DATA><TABLEDATA>" * rowxml(FIRSTROW) *
                              rowxml(EMPTYROW) * "</TABLEDATA></DATA>")

bigendian(x) = collect(reinterpret(UInt8, [hton(x)]))
bigendian(x::Complex) = vcat(bigendian(real(x)), bigendian(imag(x)))
bytesof(parts...) = vcat((p isa AbstractString ? Vector{UInt8}(p) :
                          p isa UInt8 ? [p] : bigendian(p) for p in parts)...)
counted(n) = bigendian(UInt32(n))

function binaryfirst()
    units = transcode(UInt16, "μ Cep")
    return vcat(bytesof("T", 0xff, Int16(-2), Int32(7), typemax(Int64), 1.5f0, -2.25,
                        1.0f0 + 2.0f0im, 3.5 - 4.0im),
        counted(8), bytesof("M 31 <b>", "abcd"), counted(length(units)), bytesof(units...),
        bytesof("x"), counted(3), bytesof(1.5, NaN, 3.0), bytesof(Int32(1), Int32(-1), Int32(3)),
        bytesof(1.0, 2.0, 3.0, 4.0), bytesof("abcdef"), counted(5), bytesof("abcde"),
        bytesof(0b10101010, 0b10000000, 0b10000000), counted(3), bytesof("TF?"))
end

# A row without values, as BINARY has to write it: special values and zero bytes.
binaryempty() = vcat(bytesof(0x00, 0x00, Int16(-1), Int32(-999), Int64(0), NaN32, NaN,
        complex(NaN32, NaN32), complex(NaN, NaN)),
    counted(0), bytesof("\0\0\0\0"), counted(0), bytesof("\0"), counted(0),
    bytesof(Int32(-1), Int32(-1), Int32(-1)), bytesof(NaN, NaN, NaN, NaN),
    bytesof("\0\0\0\0\0\0"), counted(0), bytesof(0x00, 0x00, 0x00), counted(0))

# The base64 of a STREAM is often broken into lines.
function lines(text)
    return join((text[i:min(i + 59, end)] for i in 1:60:length(text)), "\n")
end
streamxml(tag, bytes; fields = EVERYFIELD) = tablexml(fields *
    "<DATA><$tag><STREAM encoding=\"base64\">\n$(lines(base64encode(bytes)))\n</STREAM></$tag></DATA>")

@testset "TABLEDATA" begin
    table = onetable(AS_TABLEDATA)
    @test collect(Tables.columnnames(table)) == collect(keys(EXPECTED))
    for name in keys(EXPECTED)
        column = table[name]
        @test isequal(column[1], EXPECTED[name])
        @test column[2] === missing
        @test eltype(column) >: Missing
    end
    @test eltype(table.d) == Union{Missing,Float64}
    @test eltype(table.iv) == Union{Missing,Vector{Union{Missing,Int32}}}
    @test eltype(table.m) == Union{Missing,Matrix{Float64}}
    @test table.m[1][2, 1] == 2                # the first index runs fastest

    full = onetable(tablexml(EVERYFIELD * "<DATA><TABLEDATA>" * rowxml(FIRSTROW) *
                             "</TABLEDATA></DATA>"))
    @test full.d isa Vector{Float64} && full.c isa Vector{String}
    @test full.ds isa Vector{Vector{Float64}}
    none = onetable(tablexml(EVERYFIELD))
    @test DataAPI.nrow(none) == 0 && DataAPI.ncol(none) == 21 && none.i isa Vector{Int32}
end

@testset "BINARY2" begin
    # The bits of the second row say that no column has a value.
    bytes = vcat(zeros(UInt8, 3), binaryfirst(), fill(0xff, 3), binaryempty())
    table = onetable(streamxml("BINARY2", bytes))
    reference = onetable(AS_TABLEDATA)
    for name in keys(EXPECTED)
        @test isequal(table[name], reference[name])
        @test eltype(table[name]) == eltype(reference[name])
    end
    # A value whose bit is not set is kept, also NaN and an empty array.
    one = """<FIELD name="x" datatype="double"/>"""
    table = onetable(streamxml("BINARY2", vcat(0x00, bytesof(NaN), 0x80, bytesof(1.0)); fields = one))
    @test isnan(table.x[1]) && table.x[2] === missing
end

@testset "BINARY" begin
    table = onetable(streamxml("BINARY", vcat(binaryfirst(), binaryempty())))
    # Without bits for missing values, arrays of a fixed size are there all the same.
    fixed = (iv = [missing, missing, missing], m = fill(NaN, 2, 2), names = ["", ""],
             bits = falses(10), one = false)
    for name in keys(EXPECTED)
        @test isequal(table[name][1], EXPECTED[name])
        @test isequal(table[name][2], get(fixed, name, missing))
    end
end

@testset "a large binary table" begin
    # The XML parser takes no piece of text of more than 10 MB.
    values = collect(1.0:1_000_000)
    bytes = collect(reinterpret(UInt8, hton.(values)))
    text = streamxml("BINARY", bytes; fields = """<FIELD name="x" datatype="double"/>""")
    @test length(text) > 10_000_000
    @test onetable(text).x == values
end

@testset "what describes a table" begin
    table = onetable(AS_TABLEDATA)
    @test DataAPI.metadata(table, "name") == "t"
    @test DataAPI.metadata(table, "description") == "Two rows"
    @test DataAPI.colmetadata(table, :d, "unit") == "deg"
    @test DataAPI.colmetadata(table, "d", "description") == "Right ascension"
    @test DataAPI.colmetadata(table, 7, "ucd"; style = true) == ("pos.eq.ra", :note)
    @test DataAPI.colmetadata(table, :b, "unit", "none") == "none"
    @test_throws ArgumentError DataAPI.colmetadata(table, :b, "unit")
    @test collect(DataAPI.colmetadatakeys(table, :d)) == ["unit", "ucd", "utype", "description"]
    @test first.(collect(DataAPI.colmetadatakeys(table))) == [:l, :d]
    @test VOTable.fields(table)[7].unit == "deg" && VOTable.fields(table)[2].null == "0"

    @test Tables.istable(table) && Tables.columnaccess(table)
    @test Tables.schema(table).names == propertynames(table)
    @test Tables.getcolumn(table, 7) === table.d === table["d"] === table[7]
    @test_throws ArgumentError table.nosuch
    @test repr(table) == "VOTable.Table with 2 rows and 21 columns"
    @test occursin("\n d      Union{Missing,Float64}", repr("text/plain", table))

    # Names that a join would repeat, parameters, other resources and namespaces.
    text = """<v:VOTABLE xmlns:v="http://www.ivoa.net/xml/VOTable/v1.3">
        <v:RESOURCE type="results">
          <v:PARAM name="epoch" datatype="double" value="2000"/>
          <v:PARAM name="odd" datatype="int" value="several"/>
          <v:TABLE><v:FIELD name="ra" datatype="int"/><v:FIELD name="ra" datatype="int"/>
            <v:FIELD ID="col3" name="" datatype="int"/>
            <v:DATA><v:TABLEDATA><v:TR><v:TD>1</v:TD><v:TD>2</v:TD><v:TD>3</v:TD></v:TR></v:TABLEDATA></v:DATA>
          </v:TABLE>
        </v:RESOURCE>
        <v:RESOURCE type="meta"><v:RESOURCE><v:TABLE/></v:RESOURCE></v:RESOURCE>
      </v:VOTABLE>"""
    tables = VOTable.read(Vector{UInt8}(text))
    @test propertynames(tables[1]) == (:ra, :ra_2, :col3)
    @test [(p.field.name, p.value) for p in VOTable.params(tables[1])] ==
          [("epoch", 2000.0), ("odd", "several")]
    @test length(tables) == 2 && DataAPI.ncol(tables[2]) == 0
    @test isempty(VOTable.read(Vector{UInt8}("<VOTABLE/>")))
end

@testset "what cannot be read" begin
    int = """<FIELD name="n" datatype="int"/>"""
    nan = """<FIELD name="x" datatype="double"/><FIELD name="z" datatype="floatComplex"/>"""
    table = onetable(tablexml(nan *
        "<DATA><TABLEDATA><TR><TD>NaN</TD><TD>NaN NaN</TD></TR></TABLEDATA></DATA>"))
    @test table.x[1] === missing && table.z[1] === missing
    cells(rows; fields = int) = tablexml(fields * "<DATA><TABLEDATA>$rows</TABLEDATA></DATA>")
    @test occursin("empty", refusal(""))
    @test occursin("not well-formed", refusal("<VOTABLE>"))
    @test occursin("not a VOTable", refusal("<html/>"))
    @test occursin("gzip", refusal(UInt8[0x1f, 0x8b, 0x08]))
    @test occursin("entities", refusal("""<!DOCTYPE VOTABLE [<!ENTITY a "aa">]><VOTABLE>&a;</VOTABLE>"""))
    @test occursin("not of the datatype", refusal(cells("<TR><TD>one</TD></TR>")))
    @test occursin("one cell for each", refusal(cells("<TR><TD>1</TD><TD>2</TD></TR>")))
    @test occursin("one cell for each", refusal(cells("<TR/>")))
    @test occursin("unknown datatype", refusal(tablexml("""<FIELD name="n" datatype="integer"/>""")))
    @test occursin("no datatype", refusal(tablexml("""<FIELD name="n"/>""")))
    @test occursin("arraysize", refusal(tablexml("""<FIELD name="n" datatype="int" arraysize="a"/>""")))
    pair = """<FIELD name="n" datatype="int" arraysize="2"/>"""
    @test occursin("does not fit", refusal(cells("<TR><TD>1 2 3</TD></TR>"; fields = pair)))
    huge = """<FIELD name="n" datatype="char" arraysize="4x2000000000"/>"""
    @test occursin("does not fit", refusal(cells("<TR><TD>abcd</TD></TR>"; fields = huge)))
    short = """<FIELD name="n" datatype="char" arraysize="4x3"/>"""
    @test onetable(cells("<TR><TD>abcd</TD></TR>"; fields = short)).n == [["abcd", "", ""]]
    @test occursin("FITS", refusal(tablexml(int * "<DATA><FITS><STREAM>x</STREAM></FITS></DATA>")))
    @test occursin("another file", refusal(tablexml(int *
        """<DATA><BINARY><STREAM href="http://example.org/x"/></BINARY></DATA>""")))
    @test occursin("gzip", refusal(tablexml(int *
        """<DATA><BINARY><STREAM encoding="gzip">AAAA</STREAM></BINARY></DATA>""")))
    @test occursin("ends within a row", refusal(streamxml("BINARY", zeros(UInt8, 6); fields = int)))
    # A length that the data cannot hold is not allocated.
    list = """<FIELD name="n" datatype="double" arraysize="*"/>"""
    @test occursin("ends within a row",
                   refusal(streamxml("BINARY", counted(typemax(UInt32)); fields = list)))
    # A STREAM written as CDATA, which is left to the XML parser.
    cdata = tablexml(int * "<DATA><BINARY><STREAM encoding=\"base64\"><![CDATA[AAAABQ==]]>" *
                     "</STREAM></BINARY></DATA>")
    @test onetable(cdata).n == [5]
end

@testset "writing" begin
    columns = (flag = [true, false, missing], small = Int8[-1, 0, 1], n = Int32[1, 2, 3],
        big = [typemax(Int64), 0, typemin(Int64)], u = UInt32[0, 1, 4000000000],
        x = [1.5, NaN, -Inf], y = [Inf32, 1.0f10, -0.0f0],
        z = [1.0f0 + 2.0f0im, missing, 0.0f0im], s = ["a <b> & \"c\"\r\n", missing, "  "],
        greek = ["μ", "x", "y"], list = [[1.0, 2.0], [NaN], missing],
        grid = [[1 2; 3 4], [5 6; 7 8], missing], none = [missing, missing, missing],
        any = Any[1, missing, 3])
    bytes = VOTable.write(columns; name = "mine")
    back = only(VOTable.read(bytes))
    @test DataAPI.metadata(back, "name") == "mine"
    for name in keys(columns)
        name in (:none, :x) && continue
        @test isequal(back[name], columns[name])
    end
    # NaN stands for a missing number in TABLEDATA, though not within an array.
    @test isequal(back.x, [1.5, missing, -Inf])
    @test all(ismissing, back.none)
    @test eltype(back.small) == Union{Int16} && eltype(back.u) == Int64
    datatypes = [f.datatype for f in VOTable.fields(back)]
    @test datatypes[[1, 6, 9, 10]] == ["boolean", "double", "char", "unicodeChar"]

    # What describes a column is written back.
    table = onetable(tablexml("""<FIELD name="d" datatype="double" unit="deg" ucd="pos.eq.ra"
        utype="a&amp;b"><DESCRIPTION>&lt;ra&gt;</DESCRIPTION></FIELD>
        <DATA><TABLEDATA><TR><TD>1.5</TD></TR></TABLEDATA></DATA>"""))
    again = only(VOTable.read(VOTable.write(table)))
    for key in ("unit", "ucd", "utype", "description")
        @test DataAPI.colmetadata(again, :d, key) == DataAPI.colmetadata(table, :d, key)
    end
    # Rows are a table too.
    @test only(VOTable.read(VOTable.write([(a = 1,), (a = 2,)]))).a == [1, 2]

    for (column, reason) in (([1u"m"], "ustrip"), (["a\0b"], "control character"),
            ([[1, missing]], "missing"), ([[[1], [2]]], "datatype"), ([UInt64(2)^63], "long"),
            ([[1 2], [1, 2]], "shape"), ([:a => 1], "datatype"), (["a\xff"], "UTF-8"))
        err = thrown(() -> VOTable.write((x = column,)))
        @test err isa VOTable.FormatError && occursin(reason, err.message)
    end
    @test thrown(() -> VOTable.write((;))) isa VOTable.FormatError
    @test thrown(() -> VOTable.write(1)) isa VOTable.FormatError
    @test thrown(() -> VOTable.write((a = [1], b = [1, 2]))) isa VOTable.FormatError
end
