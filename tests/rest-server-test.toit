// Copyright (C) 2026 Toit contributors.
// Use of this source code is governed by an MIT-style license that can be
// found in the LICENSE file.

import encoding.json
import expect show *
import http
import log
import net
import rest_server show *

main:
  network := net.open
  socket := network.tcp-listen 0
  port := socket.local-address.port
  rest := RestServer socket
      --exception_data=(:: "diagnostics")
      --logger=(log.default.with-level log.FATAL-LEVEL)

  rest.get "/hello":: | _ response/RestResponse | response.ok
  rest.get "/chunked":: | _ response/RestResponse |
    // Without a content length.
    response.http_res.out.write "first "
    response.http_res.out.write "second"
  rest.get "/blog/:id":: | request/RestRequest response/RestResponse |
    response.respond 200 "blog $request.parameters[":id"]"
  rest.get "/blog/:id/comments/:comment":: | request/RestRequest response/RestResponse |
    response.respond 200 "$request.parameters[":id"] $request.parameters[":comment"]"
  rest.post "/blog":: | request/RestRequest response/RestResponse |
    response.content-type "text/plain"
    response.respond 201 request.http_req.body.read-all
  rest.post "/ignored":: | _ response/RestResponse | response.ok "ignored"
  rest.get "/throw":: throw "OH_NO"

  // Several times, since the server must be ready for the next request.
  3.repeat:
    // The server closes the connection after each request, so each one gets a new client.
    client/http.Client? := null
    get := : | path/string |
      client = http.Client network
      client.get --host="localhost" --port=port --path=path
    post := : | path/string body/ByteArray |
      client = http.Client network
      client.post body --host="localhost" --port=port --path=path

    expect-response 200 "OK\n" (get.call "/hello")
    expect-response 200 "first second" (get.call "/chunked")
    expect-response 200 "blog 499" (get.call "/blog/499")
    expect-response 200 "1 2" (get.call "/blog/1/comments/2")
    expect-response 404 "" (get.call "/unknown")
    expect-response 201 "text" (post.call "/blog" "text".to-byte-array)
    expect-response 200 "ignored" (post.call "/ignored" (ByteArray 5000))

    response := get.call "/throw"
    expect-equals 500 response.status-code
    decoded := json.decode-stream response.body
    expect-equals "OH_NO" decoded["value"]
    expect-equals "diagnostics" decoded["data"]

    client.close

  // A client that doesn't send its whole request doesn't block the server forever.
  stalled := network.tcp-connect "localhost" port
  stalled.out.write "POST /ignored HTTP/1.1\r\nContent-Length: 5\r\n\r\nab"
  client := http.Client network
  with-timeout --ms=20_000:
    expect-response 200 "OK\n" (client.get --host="localhost" --port=port --path="/hello")
  client.close
  stalled.close

  rest.close
  network.close

expect-response status/int body/string response/http.Response -> none:
  expect-equals status response.status-code
  expect-equals body response.body.read-all.to-string
