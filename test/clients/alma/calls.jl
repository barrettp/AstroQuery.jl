# The queries of the tests, shared with `record.jl`, which records the answers of ALMA to them.

using AstroQuery, SkyCoords, Unitful

# The Crab pulsar, so that no name has to be resolved.
const CRAB = ICRSCoords(deg2rad(83.63308), deg2rad(22.01447))

# A member observation of the Crab, with five files.
const MEMBER = "uid://A001/X879/X41b"

const CALLS = (
    cone = alma -> query(alma, CRAB; radius = 0.01u"°",
                         columns = ["member_ous_uid", "target_name", "frequency"], maxrec = 20),
    box = alma -> query(alma, CRAB; width = 0.02u"°", height = 0.01u"°", distinct = true,
                        columns = ["member_ous_uid", "target_name"]),
    filtered = alma -> query(alma, CRAB; radius = 0.05u"°", columns = ["member_ous_uid", "frequency"],
                             filters = ["data_rights" => "Public", "frequency" => (330, 350)],
                             maxrec = 10),
    every = alma -> query(alma, CRAB; radius = 0.01u"°", maxrec = 2),
    all = alma -> query(alma, CRAB; radius = 0.01u"°", columns = :all, maxrec = 1),
    name = alma -> query(alma, "Crab"; columns = ["member_ous_uid", "target_name"],
                         distinct = true, maxrec = 5),
    sky = alma -> query(alma; columns = ["member_ous_uid", "target_name"], distinct = true,
                        filters = "proposal_id" => "2016.1.00123.S", maxrec = 5),
    job = alma -> fetch(submit(alma, "SELECT TOP 3 member_ous_uid, target_name FROM ivoa.obscore " *
                               "WHERE proposal_id = '2016.1.00123.S'")),
    columns = alma -> columns(alma),
    products = alma -> products(alma, MEMBER),
    unknown = alma -> products(alma, "uid://A001/X0/X0"),
    nocolumn = alma -> query(alma, CRAB; radius = 0.01u"°", columns = "nosuch"),
    nofilter = alma -> query(alma, CRAB; radius = 0.01u"°", filters = "nosuch" => 1),
)
