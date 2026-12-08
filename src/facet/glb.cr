module Facet
  module GLB
    MAGIC      = 0x46546C67_u32 # "glTF" in little-endian
    VERSION    =          2_u32
    CHUNK_JSON = 0x4E4F534A_u32 # "JSON"
    CHUNK_BIN  = 0x004E4942_u32 # "BIN\0"

    struct Container
      getter json_bytes : Bytes
      getter bin_bytes : Bytes?
      getter total_length : UInt32
      getter json_chunk_length : UInt32
      getter bin_chunk_length : UInt32

      def initialize(
        @json_bytes : Bytes,
        @bin_bytes : Bytes?,
        @total_length : UInt32,
        @json_chunk_length : UInt32,
        @bin_chunk_length : UInt32,
      )
      end
    end

    def self.glb?(bytes : Bytes) : Bool
      return false if bytes.size < 4
      IO::ByteFormat::LittleEndian.decode(UInt32, bytes[0, 4]) == MAGIC
    end

    def self.pad_to_4(io : IO::Memory, pad_byte : UInt8 = 0x00_u8) : Nil
      rem = io.size % 4
      return if rem == 0
      (4 - rem).times { io.write_byte(pad_byte) }
    end

    module Reader
      def self.read(bytes : Bytes) : Container
        io = IO::Memory.new(bytes)
        read(io, available_bytes: bytes.size.to_i64)
      end

      def self.read(io : IO, available_bytes : Int64? = nil) : Container
        header = Bytes.new(12)
        bytes_read = io.read_fully?(header)
        raise ParseError.new("Invalid GLB: file is shorter than 12-byte header") unless bytes_read

        magic = IO::ByteFormat::LittleEndian.decode(UInt32, header[0, 4])
        raise ParseError.new("Invalid GLB magic: 0x#{magic.to_s(16)}") unless magic == MAGIC

        version = IO::ByteFormat::LittleEndian.decode(UInt32, header[4, 4])
        raise ParseError.new("Unsupported GLB version: #{version} (expected 2)") unless version == VERSION

        total_length = IO::ByteFormat::LittleEndian.decode(UInt32, header[8, 4])
        raise ParseError.new("Invalid GLB length: #{total_length} (< 12)") if total_length < 12_u32

        if avail = available_bytes
          if total_length.to_i64 > avail
            raise ParseError.new("Truncated GLB: header declares #{total_length} bytes, only #{avail} available")
          end
        end

        remaining = total_length.to_i64 - 12_i64
        raise ParseError.new("Invalid GLB: missing JSON chunk") if remaining < 8_i64

        # Chunk 0 MUST be JSON
        json_len, json_type = read_chunk_header(io, remaining)
        raise ParseError.new("Invalid GLB: first chunk must be JSON, got 0x#{json_type.to_s(16)}") unless json_type == CHUNK_JSON

        remaining -= 8_i64
        if json_len.to_i64 > remaining
          raise ParseError.new("Truncated GLB JSON chunk: declares #{json_len} bytes, only #{remaining} remaining")
        end

        json_bytes = Bytes.new(json_len)
        unless io.read_fully?(json_bytes)
          raise ParseError.new("Truncated GLB while reading JSON chunk")
        end
        remaining -= json_len.to_i64

        bin_bytes : Bytes? = nil
        bin_chunk_length = 0_u32

        while remaining >= 8_i64
          chunk_len, chunk_type = read_chunk_header(io, remaining)
          remaining -= 8_i64
          if chunk_len.to_i64 > remaining
            raise ParseError.new("Truncated GLB chunk: declares #{chunk_len} bytes, only #{remaining} remaining")
          end

          chunk_data = Bytes.new(chunk_len)
          unless io.read_fully?(chunk_data)
            raise ParseError.new("Truncated GLB while reading chunk data")
          end
          remaining -= chunk_len.to_i64

          if chunk_type == CHUNK_BIN && bin_bytes.nil?
            bin_bytes = chunk_data
            bin_chunk_length = chunk_len
          end
        end

        Container.new(json_bytes, bin_bytes, total_length, json_len, bin_chunk_length)
      end

      private def self.read_chunk_header(io : IO, remaining : Int64) : {UInt32, UInt32}
        raise ParseError.new("Truncated GLB chunk header") if remaining < 8_i64
        buf = Bytes.new(8)
        raise ParseError.new("Truncated GLB chunk header") unless io.read_fully?(buf)
        chunk_len = IO::ByteFormat::LittleEndian.decode(UInt32, buf[0, 4])
        chunk_type = IO::ByteFormat::LittleEndian.decode(UInt32, buf[4, 4])
        {chunk_len, chunk_type}
      end
    end

    module Writer
      def self.write(io : IO, json_bytes : Bytes, bin_bytes : Bytes? = nil) : UInt32
        json_pad = (4 - (json_bytes.size % 4)) % 4
        json_chunk_len = (json_bytes.size + json_pad).to_u32

        bin_slice = bin_bytes || Bytes.empty
        has_bin = !bin_slice.empty?
        bin_pad = has_bin ? (4 - (bin_slice.size % 4)) % 4 : 0
        bin_chunk_len = (bin_slice.size + bin_pad).to_u32

        total_length = 12_u32 + 8_u32 + json_chunk_len + (has_bin ? (8_u32 + bin_chunk_len) : 0_u32)

        # 12-byte GLB header
        io.write_bytes(MAGIC, IO::ByteFormat::LittleEndian)
        io.write_bytes(VERSION, IO::ByteFormat::LittleEndian)
        io.write_bytes(total_length, IO::ByteFormat::LittleEndian)

        # JSON chunk
        io.write_bytes(json_chunk_len, IO::ByteFormat::LittleEndian)
        io.write_bytes(CHUNK_JSON, IO::ByteFormat::LittleEndian)
        io.write(json_bytes)
        json_pad.times { io.write_byte(0x20_u8) }

        # Optional BIN chunk
        if has_bin
          io.write_bytes(bin_chunk_len, IO::ByteFormat::LittleEndian)
          io.write_bytes(CHUNK_BIN, IO::ByteFormat::LittleEndian)
          io.write(bin_slice)
          bin_pad.times { io.write_byte(0x00_u8) }
        end

        total_length
      end

      def self.to_bytes(json_bytes : Bytes, bin_bytes : Bytes? = nil) : Bytes
        io = IO::Memory.new
        write(io, json_bytes, bin_bytes)
        io.to_slice
      end
    end
  end
end
