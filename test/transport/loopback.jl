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

struct Server
    port::Int
    tcp::Sockets.TCPServer
    log::Vector{Seen}
end

url(s::Server, path; host = "127.0.0.1") = "http://$host:$(s.port)$path"

function start()
    port, tcp = listenany(ip"127.0.0.1", 8700)
    server = Server(port, tcp, Seen[])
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

function read_chunked(sock)
    body = UInt8[]
    while true
        n = parse(Int, split(readline(sock), ';')[1]; base = 16)
        n == 0 && (readline(sock); return body)
        append!(body, read(sock, n))
        readline(sock)
    end
end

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
        append!(seen.body, read_chunked(sock))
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
