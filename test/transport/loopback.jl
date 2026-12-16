"""
A small HTTP/1.1 server on 127.0.0.1 for the transport tests. It records every request it
receives and closes each connection after one response. The first part of the path selects
the response; see `handle`.
"""
module Loopback

using Sockets

struct Seen
    method::String
    target::String
    headers::Vector{Pair{String,String}}   # names in lower case
    body::Vector{UInt8}
end

header(s::Seen, name) = join((v for (k, v) in s.headers if k == name), ", ")
has(s::Seen, name) = any(kv -> first(kv) == name, s.headers)

"The file at `/file`, and how the server behaves over it."
mutable struct Served
    data::Vector{UInt8}
    etag::String               # "" for none
    ranges::Bool               # answers a Range with a part
    cut::Union{Nothing,Int}    # bytes of the next body sent before the connection is closed
    cutafter::Int             # responses to send whole before that
    changing::Bool             # a new ETag each time, and If-Range is not heeded
end
Served() = Served(UInt8[], "\"v1\"", true, nothing, 0, false)

struct Server
    port::Int
    tcp::Sockets.TCPServer
    log::Vector{Seen}
    file::Served
end

url(s::Server, path; host = "127.0.0.1") = "http://$host:$(s.port)$path"

function start()
    port, tcp = listenany(ip"127.0.0.1", 8700)
    server = Server(port, tcp, Seen[], Served())
    @async while isopen(tcp)
        sock = try
            accept(tcp)
        catch
            break
        end
        @async try
            handle(server, sock)
        catch err
            # A client that gives up closes the connection under the server.
            err isa Base.IOError || err isa EOFError || @warn "loopback server" err
        finally
            close(sock)
        end
    end
    return server
end

stop(server::Server) = close(server.tcp)

function readchunked(sock)
    body = UInt8[]
    while true
        n = parse(Int, split(readline(sock), ';')[1]; base = 16)
        n == 0 && (readline(sock); return body)
        append!(body, read(sock, n))
        readline(sock)
    end
end

# A text, and what `gzip -n` makes of it.
const PLAIN = "compressed answers are unpacked"
const PACKED = hex2bytes("1f8b08000000000000034bcecf2d284a2d2e4e4d5148cc2b2e4f2d2a56482c4a" *
                         "5528cd2b484cce4e4d0100b4c87efe1f000000")

function respond(sock, status; headers = Pair{String,String}[], body = "ok")
    io = IOBuffer()
    print(io, "HTTP/1.1 $status X\r\n")
    for (k, v) in headers
        print(io, "$k: $v\r\n")
    end
    print(io, "Content-Length: $(sizeof(body))\r\nConnection: close\r\n\r\n", body)
    write(sock, take!(io))
    flush(sock)
end

function servefile(server::Server, seen::Seen, sock)
    file = server.file
    n = length(file.data)
    etag = file.changing ? "\"v$(length(server.log))\"" : file.etag
    range = match(r"^bytes=(\d+)-(\d+)$", header(seen, "range"))
    current = file.changing || header(seen, "if-range") in ("", etag)
    status, body, extra = 200, file.data, ""
    if file.ranges && range !== nothing && current
        from, to = parse.(Int, range.captures)
        if from >= n
            return respond(sock, 416; headers = ["Content-Range" => "bytes */$n"], body = "")
        end
        to = min(to, n - 1)
        status, body, extra = 206, file.data[from+1:to+1], "Content-Range: bytes $from-$to/$n\r\n"
    end
    isempty(etag) || (extra *= "ETag: $etag\r\n")
    write(sock, "HTTP/1.1 $status X\r\n$(extra)Content-Length: $(length(body))\r\nConnection: close\r\n\r\n")
    if file.cut !== nothing && file.cutafter == 0
        write(sock, body[1:min(file.cut, end)])
        file.cut = nothing
    else
        file.cutafter = max(0, file.cutafter - 1)
        write(sock, body)
    end
    flush(sock)
end

function handle(server::Server, sock)
    words = split(readline(sock))
    length(words) == 3 || return
    method, target = String(words[1]), String(words[2])
    headers = Pair{String,String}[]
    while (line = readline(sock)) != ""
        k, v = split(line, ':'; limit = 2)
        push!(headers, lowercase(k) => String(strip(v)))
    end
    seen = Seen(method, target, headers, UInt8[])
    if lowercase(header(seen, "expect")) == "100-continue"
        write(sock, "HTTP/1.1 100 Continue\r\n\r\n")
        flush(sock)
    end
    if lowercase(header(seen, "transfer-encoding")) == "chunked"
        append!(seen.body, readchunked(sock))
    elseif has(seen, "content-length")
        append!(seen.body, read(sock, parse(Int, header(seen, "content-length"))))
    end
    push!(server.log, seen)

    path = first(split(target, '?'))
    parts = split(path, '/'; keepempty = false)
    route = isempty(parts) ? "" : parts[1]
    arg = length(parts) > 1 ? parse(Int, parts[2]) : 0
    if route == "redirect"            # /redirect/<status>, same host
        respond(sock, arg; headers = ["Location" => url(server, "/echo")])
    elseif route == "relative"        # /relative/<status>, relative Location
        respond(sock, arg; headers = ["Location" => "/echo"])
    elseif route == "cross"           # /cross/<status>, to another host name
        respond(sock, arg; headers = ["Location" => url(server, "/echo"; host = "localhost")])
    elseif route == "stallheaders"    # /stallheaders/<seconds> before the response
        sleep(arg)
        respond(sock, 200)
    elseif route == "stallbody"       # /stallbody/<seconds> half way through the body
        write(sock, "HTTP/1.1 200 X\r\nContent-Length: 10\r\nConnection: close\r\n\r\nhello")
        flush(sock)
        sleep(arg)
        write(sock, "world")
    elseif route == "status"          # /status/<status>, naming the client as some services do
        respond(sock, arg; headers = ["Content-Type" => "text/plain", "X-Client" => "10.1.2.3"],
                body = "you are 10.1.2.3 and sent $(header(seen, "authorization"))")
    elseif route == "file"
        servefile(server, seen, sock)
    elseif route == "tofile"
        respond(sock, 302; headers = ["Location" => "/file"])
    elseif route == "drip"            # /drip/<seconds>, slowly but never silent
        write(sock, "HTTP/1.1 200 X\r\nContent-Length: $(8arg)\r\nConnection: close\r\n\r\n")
        for _ in 1:2arg
            write(sock, "drip")
            flush(sock)
            sleep(0.5)
        end
    elseif route == "gzip"            # /gzip/<status>, compressed for a client that takes it
        if occursin("gzip", header(seen, "accept-encoding"))
            respond(sock, arg; headers = ["Content-Encoding" => "gzip"], body = String(copy(PACKED)))
        else
            respond(sock, arg; body = PLAIN)
        end
    elseif route == "packed"          # /packed/<status>, compressed whatever was asked for
        respond(sock, arg; headers = ["Content-Encoding" => "gzip"], body = String(copy(PACKED)))
    elseif route == "misnamed"        # /misnamed/<status>, in an encoding that there is none of
        respond(sock, arg; headers = ["Content-Encoding" => "UTF-8"], body = PLAIN)
    elseif route == "setcookie"
        respond(sock, 200; headers = ["Set-Cookie" => "session=abc; Path=/"])
    elseif route == "cookieredirect"
        respond(sock, 303; headers = ["Set-Cookie" => "session=abc; Path=/",
                                      "Location" => url(server, "/echo")])
    else
        respond(sock, 200)
    end
end

end # module
