# The queries of the tests, shared with `record.jl`, which records the answers of NED to them.

using AstroQuery, SkyCoords, Unitful

# The middle of the galaxy M 31, so that no name has to be resolved.
const CENTER = ICRSCoords(deg2rad(10.68479), deg2rad(41.269065))

const CALLS = (
    object = ned -> query(ned, "M 31"),
    alias = ned -> query(ned, "Andromeda"; columns = ["prefname", "z"]),
    unknown = ned -> query(ned, "zzz nothing"),
    cone = ned -> query(ned, CENTER; radius = 0.005u"°",
                        columns = ["prefname", "prefphytype"]),
    box = ned -> query(ned, CENTER; width = 0.01u"°", height = 0.004u"°", columns = "prefname"),
    filtered = ned -> query(ned, CENTER; radius = 0.02u"°",
                            columns = ["prefname", "prefphytype"],
                            filters = "prefphytype" => "Nova"),
    every = ned -> query(ned, CENTER; radius = 0.005u"°", columns = "prefname", maxrec = 2),
    sky = ned -> query(ned; columns = ["prefname", "z"], filters = "z" => >(7.5), maxrec = 3),
    quasars = ned -> query(ned; columns = ["prefname", "z"], maxrec = 3,
                           filters = ["prefphytype" => "QSO", "z" => (6.5, 7.0)]),
    job = ned -> fetch(submit(ned, "SELECT TOP 3 prefname FROM NEDTAP.objdir WHERE z > 7.5")),
    columns = ned -> columns(ned),
    nocolumn = ned -> query(ned; columns = "nosuch", maxrec = 1),
    nofilter = ned -> query(ned; filters = "nosuch" => 1, maxrec = 1),
)
