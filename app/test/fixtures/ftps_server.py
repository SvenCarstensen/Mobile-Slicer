"""One loopback-only FTPS exchange with OpenSSL's TLS close notification."""

import socket
import ssl
import sys
from pathlib import Path


certificate, key, version, mode, destination = sys.argv[1:]
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.minimum_version = context.maximum_version = getattr(ssl.TLSVersion, version)
context.load_cert_chain(certificate, key)


def listener():
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.bind(("127.0.0.1", 0))
    server.listen(1)
    server.settimeout(10)
    return server


with listener() as control_listener:
    print(control_listener.getsockname()[1], flush=True)
    raw_control, _ = control_listener.accept()
    raw_control.settimeout(10)
    with context.wrap_socket(raw_control, server_side=True) as control:
        commands = control.makefile("rb")
        control.sendall(b"220 Ready.\r\n")
        for request, reply in [
            (b"USER bblp", b"331 Password required."),
            (b"PASS ftps-fixture", b"230 Logged in."),
            (b"PBSZ 0", b"200 OK."),
            (b"PROT P", b"200 OK."),
            (b"TYPE I", b"200 OK."),
        ]:
            assert commands.readline() == request + b"\r\n"
            control.sendall(reply + b"\r\n")

        assert commands.readline() == b"PASV\r\n"
        with listener() as data_listener:
            high, low = divmod(data_listener.getsockname()[1], 256)
            control.sendall(f"227 Passive (192,0,2,1,{high},{low}).\r\n".encode())
            command = commands.readline()
            if mode == "list":
                assert command == b"MLSD /\r\n"
            else:
                assert command.startswith(b"STOR /")
            raw_data, _ = data_listener.accept()
            raw_data.settimeout(10)
            control.sendall(b"150 Opening protected data connection.\r\n")
            with context.wrap_socket(raw_data, server_side=True) as data:
                assert data.session_reused
                if mode == "list":
                    data.sendall(b"type=file;size=1802; part.3mf\r\n")
                else:
                    with Path(destination).open("wb") as target:
                        while chunk := data.recv(16384):
                            target.write(chunk)
                with data.unwrap():
                    pass

        control.sendall(b"226 Transfer complete.\r\n")
