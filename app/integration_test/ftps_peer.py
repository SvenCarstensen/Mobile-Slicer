"""TLS FTPS fixture for the mobile network integration test."""

import argparse
import hashlib
import re
import socket
import ssl
from pathlib import Path
from tempfile import TemporaryDirectory

CONTROL_PORT = 39090
DATA_PORT = 39091
JOB_NAME = re.compile(rb"/[a-zA-Z0-9_-]+-[0-9a-f]{32}\.gcode\Z")
TIMELAPSE_PATH = b"/timelapse/Test timelapse.mp4"
TIMELAPSE_CONTENT = bytes.fromhex("000000106674797069736f6d00000000")
TIMELAPSE_MODIFIED = b"20261215084015"


def listener(port):
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", port))
    server.listen(1)
    return server


def context(directory, fixture, name):
    key = directory / "fixture.key"
    certificate = directory / f"{name}.pem"
    key.write_text(fixture["testKey"])
    certificate.write_text(fixture[name])
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(certificate, key)
    return tls


class FtpsPeer:
    def __init__(self, primary, other, data_port):
        self.primary = primary
        self.other = other
        self.data_port = data_port
        self.uploads = {}
        self.rejected = None

    def serve(self, raw_control):
        raw_control.settimeout(12)
        with self.primary.wrap_socket(raw_control, server_side=True) as control:
            commands = control.makefile("rb")
            control.sendall(b"220 Test printer\r\n")
            for command, reply in [
                (b"USER bblp", b"331 Password required"),
                (b"PASS 12345678", b"230 Logged in"),
                (b"PBSZ 0", b"200 OK"),
                (b"PROT P", b"200 OK"),
                (b"TYPE I", b"200 OK"),
            ]:
                assert commands.readline() == command + b"\r\n", command
                if reply is not None:
                    control.sendall(reply + b"\r\n")

            while line := commands.readline():
                request = line.rstrip(b"\r\n")
                if request == b"SIZE " + TIMELAPSE_PATH:
                    control.sendall(f"213 {len(TIMELAPSE_CONTENT)}\r\n".encode())
                elif request == b"MDTM " + TIMELAPSE_PATH:
                    control.sendall(b"213 " + TIMELAPSE_MODIFIED + b"\r\n")
                else:
                    assert request == b"PASV", request
                    self.transfer(control, commands)

    def transfer(self, control, commands):
        with listener(self.data_port) as data_listener:
            high, low = divmod(data_listener.getsockname()[1], 256)
            control.sendall(
                f"227 Passive (192,0,2,1,{high},{low}).\r\n".encode()
            )
            request = commands.readline().rstrip(b"\r\n")
            raw_data, _ = data_listener.accept()
            raw_data.settimeout(12)
            control.sendall(b"150 Opening protected data connection\r\n")
            if request.startswith(b"STOR /Different-printer-identity-"):
                self.wrong_identity(raw_data)
                control.sendall(b"522 Incorrect data TLS identity\r\n")
                return

            with self.primary.wrap_socket(raw_data, server_side=True) as data:
                assert data.session_reused
                if request == b"MLSD /":
                    data.sendall(self.listing().encode())
                elif request == b"NLST /timelapse/":
                    data.sendall(TIMELAPSE_PATH + b"\r\n/timelapse/thumbnail/fake.mp4\r\n")
                elif request == b"RETR " + TIMELAPSE_PATH:
                    data.sendall(TIMELAPSE_CONTENT)
                else:
                    verb, name = request.split(b" ", 1)
                    assert verb == b"STOR" and JOB_NAME.fullmatch(name)
                    content = self.read_job(data)
                    assert content.startswith(b"G90\n")
                    content.decode("utf-8")
                    self.uploads[name[1:].decode()] = (
                        len(content),
                        hashlib.sha256(content).hexdigest(),
                    )
                with data.unwrap():
                    pass
            control.sendall(b"226 Transfer complete\r\n")

    def wrong_identity(self, raw_data):
        try:
            with self.other.wrap_socket(raw_data, server_side=True) as data:
                assert not data.session_reused
                self.rejected = len(self.read_job(data))
        except ssl.SSLError:
            self.rejected = 0

    @staticmethod
    def read_job(data):
        content = bytearray()
        while chunk := data.recv(16384):
            content.extend(chunk)
            assert len(content) <= 1024 * 1024
        return content

    def listing(self):
        lines = ["type=file;size=123; cube.gcode\r\n"]
        for name, (size, digest) in self.uploads.items():
            lines.append(f"type=file;size={size}; {name}\r\n")
            lines.append(f"type=file;size=0; {name}.{digest}.sha256\r\n")
        if self.rejected is not None:
            lines.append(f"type=file;size={self.rejected}; rejected-data\r\n")
        return "".join(lines)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--control-port", type=int, default=CONTROL_PORT)
    parser.add_argument("--data-port", type=int, default=DATA_PORT)
    ports = parser.parse_args()
    source = Path(__file__).with_name("network_fixture.dart").read_text()
    fixture = dict(re.findall(r"const (\w+) = r'''(.*?)'''", source, re.S))
    with TemporaryDirectory(prefix="mobile-slicer-ftps-") as directory:
        peer = FtpsPeer(
            context(Path(directory), fixture, "testCertificate"),
            context(Path(directory), fixture, "otherPrinterCertificate"),
            ports.data_port,
        )
        with listener(ports.control_port) as server:
            port = server.getsockname()[1]
            print(f"FTPS fixture listening on 127.0.0.1:{port}", flush=True)
            while True:
                connection, _ = server.accept()
                try:
                    with connection:
                        peer.serve(connection)
                except (AssertionError, OSError, ValueError) as error:
                    print(f"FTPS fixture rejected connection: {error}", flush=True)


if __name__ == "__main__":
    main()
