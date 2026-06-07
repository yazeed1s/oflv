package main

import "core:fmt"
import "core:os"

// tag types
TAG_AUDIO :: 8
TAG_VIDEO :: 9
TAG_SCRIPT :: 18

// video codec ids
CODEC_AVC :: 7

// video frame types
FRAME_KEY :: 1
FRAME_INTER :: 2

// AVC packet types
AVC_SEQ_HDR :: 0
AVC_NALU :: 1
AVC_END_SEQ :: 2

// audio sound formats
SND_AAC :: 10

// AAC packet types
AAC_SEQ_HDR :: 0
AAC_RAW :: 1

// general FLV sizes
FLV_MIN_HEADER_SIZE :: 9
FLV_TAG_HEADER_SIZE :: 11
FLV_PREV_TAG_SIZE :: 4

//structs

FlvHeader :: struct {
	signature:   string,
	version:     u8,
	flags:       u8,
	has_audio:   bool,
	has_video:   bool,
	data_offset: u32,
}

FlvTagHeader :: struct {
	tag_type:  u8,
	data_size: u32,
	timestamp: u32,
	stream_id: u32,
}

FlvTag :: struct {
	offset:        u32,
	header:        FlvTagHeader,
	payload:       []u8,
	prev_tag_size: u32,
}

Flv :: struct {
	data:            []u8,
	header:          FlvHeader,
	prev_tag_size_0: u32,
	tags:            [dynamic]FlvTag,
}

// video tag payload, first byte splits into frame_type + codec_id
//
//   +--------+----------+------------------+----------+
//   | ft  ci | pkt_type |  comp_time (3B)  |  data..  |
//   |  4b  4b|    1B    |        3B        |          |
//   +--------+----------+------------------+----------+
//   pkt_type and comp_time only when ci == CODEC_AVC
//
FlvVideoPayload :: struct {
	frame_type:       u8,
	codec_id:         u8,
	avc_packet_type:  u8,
	composition_time: i32,
	data:             []u8,
}

// from the AVC sequence header, tells us how to read NALUs later
//
//   +--------+------+--------+-------+-----+--------+----------+--------+----------+
//   | cfgVer | prof | compat | level | nls | numSPS | SPS recs | numPPS | PPS recs |
//   |   1B   |  1B  |   1B   |  1B   | 1B  |   1B   |  ...     |   1B   |  ...     |
//   +--------+------+--------+-------+-----+--------+----------+--------+----------+
//   nls lower 2 bits + 1 = actual nal_len_size
//   numSPS lower 5 bits = count
//   each record: 2B big-endian length then that many bytes
//
AvcConfig :: struct {
	config_version: u8,
	profile:        u8,
	compat:         u8,
	level:          u8,
	nal_len_size:   u8,
	sps:            [dynamic][]u8,
	pps:            [dynamic][]u8,
}

// one NALU extracted from an AVC NALU packet
AvcNalu :: struct {
	offset:   u32,
	size:     u32,
	nal_type: u8,
	data:     []u8,
}

// audio tag payload, first byte packs 4 fields
//
//   +----+----+----+----+----------+-------+
//   | sf | sr | ss | st | pkt_type | data  |
//   | 4b | 2b | 1b | 1b |    1B    |       |
//   +----+----+----+----+----------+-------+
//   sf=sound_format sr=sound_rate ss=sound_size st=sound_type
//   pkt_type only for AAC (sf == 10)
//
FlvAudioPayload :: struct {
	sound_format:    u8,
	sound_rate:      u8,
	sound_size:      u8,
	sound_type:      u8,
	aac_packet_type: u8,
	data:            []u8,
}

// from the AAC sequence header, first 13 bits packed into 2 bytes
//
//   +-----------------+------------------+----------------+
//   | obj_type (5 b)  | samp_rate_idx(4b)| chan_cfg (4 b) |
//   +-----------------+------------------+----------------+
//
AacConfig :: struct {
	audio_object_type: u8,
	sample_rate_index: u8,
	channel_config:    u8,
}

AmfKind :: enum u8 {
	Number      = 0,
	Boolean     = 1,
	String      = 2,
	Object      = 3,
	Null        = 5,
	EcmaArray   = 8,
	StrictArray = 10,
	Unsupported = 0xFF,
}

// simple AMF0 value, only holds types we actually print
AmfValue :: struct {
	kind: AmfKind,
	num:  f64,
	b:    bool,
	str:  string,
}

check_file :: proc(s: string) -> bool {
	return os.exists(s)
}

// tries to delete the file, returns 0 on success
del_file :: proc(s: string) -> int {
	err := os.remove_all(s)
	if err != os.ERROR_NONE {
		fmt.println("failed to delete file:", err)
		return -1
	}
	return !check_file(s) ? 0 : -1
}

run_cmd :: proc(fname: string, cmd: []string) -> (string, bool) {
	p := os.Process_Desc {
		command = cmd,
	}
	s, out, err_out, err := os.process_exec(p, context.allocator)
	defer delete(out)
	defer delete(err_out)
	if err != os.ERROR_NONE {
		fmt.println("failed to run ffmpeg:", err)
		return "", false
	}
	if !s.success {
		fmt.println("ffmpeg exited with code:", s.exit_code)
		fmt.println(string(err_out))
		return "", false
	}
	fmt.println("created", fname)
	return fname, true
}

// generates h264.flv, video only, deletes old copy first
ffmpeg_gen_flv :: proc() -> (string, bool) {
	f := "h264.flv"
	if check_file(f) {
		fmt.printf("found %s, deleting\n", f)
		if del_file(f) != 0 {
			return "", false
		}
	}
	cmd := []string {
		"ffmpeg",
		"-y",
		"-f",
		"lavfi",
		"-i",
		"testsrc=size=320x240:rate=30",
		"-t",
		"3",
		"-c:v",
		"libx264",
		"-preset",
		"ultrafast",
		"-pix_fmt",
		"yuv420p",
		"-f",
		"flv",
		f,
	}
	return run_cmd(f, cmd)
}

// generates av.flv, video + AAC audio, deletes old copy first
ffmpeg_gen_flv_av :: proc() -> (string, bool) {
	f := "av.flv"
	if check_file(f) {
		fmt.printf("found %s, deleting\n", f)
		if del_file(f) != 0 {
			return "", false
		}
	}
	cmd := []string {
		"ffmpeg",
		"-y",
		"-f",
		"lavfi",
		"-i",
		"testsrc=size=320x240:rate=30",
		"-f",
		"lavfi",
		"-i",
		"sine=frequency=1000:sample_rate=44100",
		"-t",
		"3",
		"-c:v",
		"libx264",
		"-preset",
		"ultrafast",
		"-pix_fmt",
		"yuv420p",
		"-c:a",
		"aac",
		"-f",
		"flv",
		f,
	}
	return run_cmd(f, cmd)
}


// FLV stores numbers big endian, first byte is most significant
//
//   [0]   [1]   [2]   [3]
//   <<24  <<16  <<8   <<0   then OR together
//
be_u32 :: proc(b: []u8) -> u32 {
	return (u32(b[0]) << 24) | (u32(b[1]) << 16) | (u32(b[2]) << 8) | u32(b[3])
}

// same but 3 bytes, FLV uses this a lot for sizes and timestamps
//
//   [0]   [1]   [2]
//   <<16  <<8   <<0
//
be_u24 :: proc(b: []u8) -> u32 {
	return (u32(b[0]) << 16) | (u32(b[1]) << 8) | u32(b[2])
}

be_u16 :: proc(b: []u8) -> u16 {
	return (u16(b[0]) << 8) | u16(b[1])
}

// signed 24-bit, used for AVC composition time
// if bit 23 is set we sign-extend into the top byte
be_i24 :: proc(b: []u8) -> i32 {
	v := i32(be_u24(b))
	if (v & 0x800000) != 0 {
		v |= transmute(i32)u32(0xFF000000)
	}
	return v
}

// AMF0 stores f64 as 8 bytes big-endian IEEE 754
be_f64 :: proc(b: []u8) -> f64 {
	raw :=
		u64(b[0]) << 56 |
		u64(b[1]) << 48 |
		u64(b[2]) << 40 |
		u64(b[3]) << 32 |
		u64(b[4]) << 24 |
		u64(b[5]) << 16 |
		u64(b[6]) << 8 |
		u64(b[7])
	return transmute(f64)raw
}

tag_name :: proc(t: u8) -> string {
	switch t {
	case TAG_AUDIO:
		return "audio"
	case TAG_VIDEO:
		return "video"
	case TAG_SCRIPT:
		return "script"
	}
	return "unknown"
}

frame_name :: proc(t: u8) -> string {
	switch t {
	case FRAME_KEY:
		return "key"
	case FRAME_INTER:
		return "inter"
	}
	return "unknown"
}

codec_name :: proc(c: u8) -> string {
	switch c {
	case CODEC_AVC:
		return "AVC/H.264"
	}
	return "unknown"
}

avc_type_name :: proc(t: u8) -> string {
	switch t {
	case AVC_SEQ_HDR:
		return "seq_hdr"
	case AVC_NALU:
		return "nalu"
	case AVC_END_SEQ:
		return "end_seq"
	}
	return "unknown"
}

snd_fmt_name :: proc(f: u8) -> string {
	switch f {
	case 0:
		return "PCM"
	case 1:
		return "ADPCM"
	case 2:
		return "MP3"
	case 3:
		return "PCM_LE"
	case 4:
		return "Nelly16k"
	case 5:
		return "Nelly8k"
	case 6:
		return "Nelly"
	case 7:
		return "G711A"
	case 8:
		return "G711U"
	case SND_AAC:
		return "AAC"
	case 11:
		return "Speex"
	case 14:
		return "MP3_8k"
	case 15:
		return "device"
	}
	return "unknown"
}

aac_type_name :: proc(t: u8) -> string {
	switch t {
	case AAC_SEQ_HDR:
		return "seq_hdr"
	case AAC_RAW:
		return "raw"
	}
	return "unknown"
}

nalu_name :: proc(t: u8) -> string {
	switch t {
	case 1:
		return "non-IDR"
	case 5:
		return "IDR"
	case 6:
		return "SEI"
	case 7:
		return "SPS"
	case 8:
		return "PPS"
	case 9:
		return "AUD"
	}
	return "unknown"
}

sample_rate_name :: proc(idx: u8) -> string {
	rates := [13]string {
		"96000",
		"88200",
		"64000",
		"48000",
		"44100",
		"32000",
		"24000",
		"22050",
		"16000",
		"12000",
		"11025",
		"8000",
		"7350",
	}
	if int(idx) < len(rates) {
		return rates[idx]
	}
	return "unknown"
}


get_flv_header_size :: proc(d: []u8) -> (u32, bool) {
	if len(d) < FLV_MIN_HEADER_SIZE {
		fmt.println("file too small for FLV header")
		return 0, false
	}
	if d[0] != 'F' || d[1] != 'L' || d[2] != 'V' {
		fmt.println("not FLV")
		return 0, false
	}
	// bytes 5..8 tell us where the header ends and tags begin
	data_offset := be_u32(d[5:9])
	if data_offset < FLV_MIN_HEADER_SIZE {
		fmt.println("bad FLV data offset:", data_offset)
		return 0, false
	}
	if int(data_offset) > len(d) {
		fmt.println("header size bigger than file")
		return 0, false
	}
	return data_offset, true
}

// FLV file starts with this fixed header:
//
//   +-------+---------+-------+------------+
//   | "FLV" | version | flags | dataOffset |
//   |  3B   |   1B    |  1B   |    4B      |
//   +-------+---------+-------+------------+
//
// dataOffset says where tags start, usually 9 but we read it from the file
parse_header :: proc(d: []u8, header_size: u32) -> (FlvHeader, bool) {
	h := FlvHeader{}
	if len(d) < int(header_size) {
		fmt.println("not enough bytes for full header")
		return h, false
	}
	if d[0] != 'F' || d[1] != 'L' || d[2] != 'V' {
		fmt.println("bad signature")
		return h, false
	}
	h.signature = string(d[0:3])
	h.version = d[3]
	h.flags = d[4]
	h.data_offset = header_size
	if h.version != 1 {
		fmt.println("unsupported FLV version:", h.version)
		return h, false
	}
	// bit 0 = has video, bit 2 = has audio
	h.has_video = (h.flags & 0x01) != 0
	h.has_audio = (h.flags & 0x04) != 0
	return h, true
}

// every tag starts with an 11 byte header:
//
//   +---------+----------+-----------+-------+----------+
//   | tagType | dataSize | timestamp | tsExt | streamID |
//   |   1B    |    3B    |    3B     |  1B   |    3B    |
//   +---------+----------+-----------+-------+----------+
//
// timestamp is a bit weird - 3 low bytes + tsExt goes into the top byte
// payload follows immediately, its length is dataSize
parse_tag_header :: proc(d: []u8, off: int) -> (FlvTagHeader, bool) {
	t := FlvTagHeader{}
	if off + FLV_TAG_HEADER_SIZE > len(d) {
		fmt.println("not enough bytes for tag header")
		return t, false
	}
	t.tag_type = d[off]
	t.data_size = be_u24(d[off + 1:off + 4])
	ts_low := be_u24(d[off + 4:off + 7])
	ts_ext := u32(d[off + 7])
	t.timestamp = (ts_ext << 24) | ts_low
	t.stream_id = be_u24(d[off + 8:off + 11])
	return t, true
}

// file layout:
//
//   +------------+--------+-----+---------+------+-----+---------+------+-- ...
//   | FLV header | size=0 | hdr | payload | size | hdr | payload | size |
//   +------------+--------+-----+---------+------+-----+---------+------+-- ...
//                ^        ^                      ^
//                |        first tag              next tag
//                dataOffset
//
// `size` after each tag should equal 11 + dataSize, we check it as we go
parse_flv :: proc(f: string) -> (Flv, bool) {
	flv := Flv{}
	st, stat_err := os.stat(f, context.allocator)
	if stat_err != os.ERROR_NONE {
		fmt.println("failed to stat file:", stat_err)
		return flv, false
	}
	fmt.println("file size:", st.size, "bytes")
	d, read_err := os.read_entire_file(f, context.allocator)
	if read_err != os.ERROR_NONE {
		fmt.println("failed to read file:", read_err)
		return flv, false
	}
	// flv.data owns the allocation, tag payloads are slices into it so don't free d here
	flv.data = d
	fmt.println("read bytes:", len(flv.data))
	hz, size_ok := get_flv_header_size(flv.data)
	if !size_ok {
		delete(flv.data)
		return flv, false
	}
	h, header_ok := parse_header(flv.data, hz)
	if !header_ok {
		delete(flv.data)
		return flv, false
	}
	flv.header = h
	fmt.println("version:", flv.header.version)
	fmt.println("has audio:", flv.header.has_audio)
	fmt.println("has video:", flv.header.has_video)
	fmt.println("header size:", flv.header.data_offset)
	off := int(flv.header.data_offset)
	// PreviousTagSize0 is always 0??
	if off + FLV_PREV_TAG_SIZE > len(flv.data) {
		fmt.println("missing PreviousTagSize0")
		delete(flv.data)
		return flv, false
	}
	flv.prev_tag_size_0 = be_u32(flv.data[off:off + FLV_PREV_TAG_SIZE])
	fmt.println("previous tag size 0:", flv.prev_tag_size_0)
	off += FLV_PREV_TAG_SIZE
	fmt.println("first tag offset:", off)
	flv.tags = make([dynamic]FlvTag)
	for off < len(flv.data) {
		tag_offset := off
		tag_header, tag_ok := parse_tag_header(flv.data, off)
		if !tag_ok {
			delete(flv.tags)
			delete(flv.data)
			return flv, false
		}
		off += FLV_TAG_HEADER_SIZE
		ps := off
		pe := ps + int(tag_header.data_size)
		if pe > len(flv.data) {
			fmt.println("tag payload goes past file")
			delete(flv.tags)
			delete(flv.data)
			return flv, false
		}
		payload := flv.data[ps:pe]
		off = pe
		if off + FLV_PREV_TAG_SIZE > len(flv.data) {
			fmt.println("missing previous tag size")
			delete(flv.tags)
			delete(flv.data)
			return flv, false
		}
		prev_tagz := be_u32(flv.data[off:off + FLV_PREV_TAG_SIZE])
		exp_prev := u32(FLV_TAG_HEADER_SIZE) + tag_header.data_size
		if prev_tagz != exp_prev {
			fmt.println("bad previous tag size at offset", tag_offset)
			fmt.println("  expected:", exp_prev, "got:", prev_tagz)
			delete(flv.tags)
			delete(flv.data)
			return flv, false
		}
		append(
			&flv.tags,
			FlvTag {
				offset = u32(tag_offset),
				header = tag_header,
				payload = payload,
				prev_tag_size = prev_tagz,
			},
		)
		off += FLV_PREV_TAG_SIZE
	}
	fmt.println("parsed tags:", len(flv.tags))
	return flv, true
}


// video payload layout:
//
//   +--------+----------+----------------+----------+
//   | ft  ci | pkt_type | comp_time (3B) |  data..  |
//   |  4b  4b|    1B    |       3B       |          |
//   +--------+----------+----------------+----------+
//   ft=frame_type ci=codec_id
//   pkt_type and comp_time only when ci == CODEC_AVC
//
parse_video_payload :: proc(p: []u8) -> (FlvVideoPayload, bool) {
	v := FlvVideoPayload{}
	if len(p) < 1 {
		fmt.println("video payload too short")
		return v, false
	}
	v.frame_type = (p[0] >> 4) & 0x0F
	v.codec_id = p[0] & 0x0F
	if v.codec_id != CODEC_AVC {
		v.data = p[1:]
		return v, true
	}
	if len(p) < 5 {
		fmt.println("AVC payload too short")
		return v, false
	}
	v.avc_packet_type = p[1]
	v.composition_time = be_i24(p[2:5])
	v.data = p[5:]
	return v, true
}


// AVCDecoderConfigurationRecord layout:
//
//   +--------+------+--------+-------+-----+--------+----------+--------+----------+
//   | cfgVer | prof | compat | level | nls | numSPS | SPS recs | numPPS | PPS recs |
//   |   1B   |  1B  |   1B   |  1B   | 1B  |   1B   | ...      |   1B   | ...      |
//   +--------+------+--------+-------+-----+--------+----------+--------+----------+
//   each SPS/PPS record: 2B big-endian length then that many bytes
//
parse_avc_config :: proc(d: []u8) -> (AvcConfig, bool) {
	c := AvcConfig{}
	if len(d) < 6 {
		fmt.println("avc config too short")
		return c, false
	}
	c.config_version = d[0]
	c.profile = d[1]
	c.compat = d[2]
	c.level = d[3]
	c.nal_len_size = (d[4] & 0x03) + 1
	num_sps := int(d[5] & 0x1F)
	off := 6
	c.sps = make([dynamic][]u8)
	for i := 0; i < num_sps; i += 1 {
		if off + 2 > len(d) {
			fmt.println("avc config: missing SPS length")
			free_avc_config(&c)
			return c, false
		}
		n := int(be_u16(d[off:off + 2]))
		off += 2
		if off + n > len(d) {
			fmt.println("avc config: SPS goes past buffer")
			free_avc_config(&c)
			return c, false
		}
		append(&c.sps, d[off:off + n])
		off += n
	}
	if off >= len(d) {
		fmt.println("avc config: missing numPPS")
		free_avc_config(&c)
		return c, false
	}
	num_pps := int(d[off])
	off += 1
	c.pps = make([dynamic][]u8)
	for i := 0; i < num_pps; i += 1 {
		if off + 2 > len(d) {
			fmt.println("avc config: missing PPS length")
			free_avc_config(&c)
			return c, false
		}
		n := int(be_u16(d[off:off + 2]))
		off += 2
		if off + n > len(d) {
			fmt.println("avc config: PPS goes past buffer")
			free_avc_config(&c)
			return c, false
		}
		append(&c.pps, d[off:off + n])
		off += n
	}
	return c, true
}

free_avc_config :: proc(c: ^AvcConfig) {
	delete(c.sps)
	delete(c.pps)
}

print_avc_config :: proc(c: AvcConfig) {
	fmt.printf(
		"    avc: profile=%d compat=%d level=%d nal_len=%d sps=%d pps=%d\n",
		c.profile,
		c.compat,
		c.level,
		c.nal_len_size,
		len(c.sps),
		len(c.pps),
	)
}

// NALU packet layout:
//
//   +--------+---------+  +--------+---------+ ...
//   | length |  NALU   |  | length |  NALU   |
//   | nls B  |         |  | nls B  |         |
//   +--------+---------+  +--------+---------+
//   nls = nal_len_size from AVC config (1, 2, 3, or 4)
//   nal_type = first byte of NALU & 0x1F
//
parse_avc_nalus :: proc(d: []u8, nls: u8) -> ([dynamic]AvcNalu, bool) {
	nalus := make([dynamic]AvcNalu)
	off := 0
	for off < len(d) {
		if off + int(nls) > len(d) {
			fmt.println("nalu: not enough bytes for length")
			delete(nalus)
			return nalus, false
		}
		sz: u32 = 0
		switch nls {
		case 1:
			sz = u32(d[off])
		case 2:
			sz = u32(be_u16(d[off:off + 2]))
		case 3:
			sz = be_u24(d[off:off + 3])
		case 4:
			sz = be_u32(d[off:off + 4])
		}
		off += int(nls)
		if sz == 0 {
			continue
		}
		if off + int(sz) > len(d) {
			fmt.println("nalu: data goes past buffer")
			delete(nalus)
			return nalus, false
		}
		data := d[off:off + int(sz)]
		nal_type := data[0] & 0x1F
		append(&nalus, AvcNalu{offset = u32(off), size = sz, nal_type = nal_type, data = data})
		off += int(sz)
	}
	return nalus, true
}


// audio payload layout:
//
//   +---+---+---+---+----------+-------+
//   | sf  sr  ss  st | pkt_type | data  |
//   |      1B        |    1B    |       |
//   +---+---+---+---+----------+-------+
//   sf=sound_format(4b) sr=sound_rate(2b) ss=sound_size(1b) st=sound_type(1b)
//   pkt_type only for AAC (sf == 10)
//
parse_audio_payload :: proc(p: []u8) -> (FlvAudioPayload, bool) {
	a := FlvAudioPayload{}
	if len(p) < 1 {
		fmt.println("audio payload too short")
		return a, false
	}
	a.sound_format = (p[0] >> 4) & 0x0F
	a.sound_rate = (p[0] >> 2) & 0x03
	a.sound_size = (p[0] >> 1) & 0x01
	a.sound_type = p[0] & 0x01
	if a.sound_format != SND_AAC {
		a.data = p[1:]
		return a, true
	}
	if len(p) < 2 {
		fmt.println("AAC payload too short")
		return a, false
	}
	a.aac_packet_type = p[1]
	a.data = p[2:]
	return a, true
}

// AudioSpecificConfig, first 13 bits packed into 2 bytes:
//
//   +-----------------+------------------+----------------+
//   | obj_type (5 b)  | samp_rate_idx(4b)| chan_cfg (4 b) |
//   +-----------------+------------------+----------------+
//
parse_aac_config :: proc(d: []u8) -> (AacConfig, bool) {
	c := AacConfig{}
	if len(d) < 2 {
		fmt.println("aac config too short")
		return c, false
	}
	c.audio_object_type = (d[0] >> 3) & 0x1F
	c.sample_rate_index = ((d[0] & 0x07) << 1) | (d[1] >> 7)
	c.channel_config = (d[1] >> 3) & 0x0F
	return c, true
}


// true if we are sitting on the end-of-object marker 0x00 0x00 0x09
amf_at_end :: proc(d: []u8, off: int) -> bool {
	return off + 3 <= len(d) && d[off] == 0x00 && d[off + 1] == 0x00 && d[off + 2] == 0x09
}

// advance past one AMF0 value without storing it, for skipping unknown/nested types
amf_skip_val :: proc(d: []u8, off: ^int) -> bool {
	if off^ >= len(d) {
		return false
	}
	kind := d[off^]
	off^ += 1
	switch kind {
	case 0x00:
		// number = 8 bytes
		if off^ + 8 > len(d) {
			return false
		}
		off^ += 8
	case 0x01:
		// bool = 1 byte
		if off^ >= len(d) {
			return false
		}
		off^ += 1
	case 0x02:
		// str = 2B length + data
		if off^ + 2 > len(d) {
			return false
		}
		n := int(be_u16(d[off^:off^ + 2]))
		off^ += 2
		if off^ + n > len(d) {
			return false
		}
		off^ += n
	case 0x08:
		// ecma array = ~~4B count, then like object
		if off^ + 4 > len(d) {
			return false
		}
		off^ += 4
		fallthrough
	case 0x03:
		// object iz a key-value pairs until end marker
		for !amf_at_end(d, off^) && off^ < len(d) {
			if off^ + 2 > len(d) {
				return false
			}
			n := int(be_u16(d[off^:off^ + 2]))
			off^ += 2
			if off^ + n > len(d) {
				return false
			}
			off^ += n
			if !amf_skip_val(d, off) {
				return false
			}
		}
		if off^ + 3 > len(d) {
			return false
		}
		off^ += 3 // consume end marker
	case 0x05: // null= no bytes
	case 0x0B:
		// data = 8 bytes double + 2 bytes timezone
		if off^ + 10 > len(d) {
			return false
		}
		off^ += 10
	case 0x0A:
		// sarray = 4B count then that many values
		if off^ + 4 > len(d) {
			return false
		}
		cnt := int(be_u32(d[off^:off^ + 4]))
		off^ += 4
		for i := 0; i < cnt; i += 1 {
			if !amf_skip_val(d, off) {
				return false
			}
		}
	}
	return true
}

// reads a 2B-length prefixed string, returns a slice into d (no alloc)
amf_read_str :: proc(d: []u8, off: ^int) -> (string, bool) {
	if off^ + 2 > len(d) {
		return "", false
	}
	n := int(be_u16(d[off^:off^ + 2]))
	off^ += 2
	if off^ + n > len(d) {
		return "", false
	}
	s := string(d[off^:off^ + n])
	off^ += n
	return s, true
}

amf_read_num :: proc(d: []u8, off: ^int) -> (f64, bool) {
	if off^ + 8 > len(d) {
		return 0, false
	}
	v := be_f64(d[off^:off^ + 8])
	off^ += 8
	return v, true
}

amf_read_val :: proc(d: []u8, off: ^int) -> (AmfValue, bool) {
	v := AmfValue{}
	if off^ >= len(d) {
		return v, false
	}
	kind := d[off^]
	off^ += 1
	switch kind {
	case 0x00:
		v.kind = .Number
		n, ok := amf_read_num(d, off)
		if !ok {
			return v, false
		}
		v.num = n
	case 0x01:
		v.kind = .Boolean
		if off^ >= len(d) {
			return v, false
		}
		v.b = d[off^] != 0
		off^ += 1
	case 0x02:
		v.kind = .String
		s, ok := amf_read_str(d, off)
		if !ok {
			return v, false
		}
		v.str = s
	case 0x03:
		v.kind = .Object
	case 0x05:
		v.kind = .Null
	case 0x08:
		v.kind = .EcmaArray
		if off^ + 4 > len(d) {
			return v, false
		}
		off^ += 4 // skip approximate count
	case 0x0A:
		v.kind = .StrictArray
	case:
		v.kind = .Unsupported
	}
	return v, true
}

// parses a script tag payload and prints what it finds
// AMF0 format string (event name), then an object or ECMA array of key-value pairs
parse_script_metadata :: proc(d: []u8) -> bool {
	off := 0
	if off >= len(d) || d[off] != 0x02 {
		fmt.println("  script: expected string first")
		return false
	}
	off += 1
	ev, ev_ok := amf_read_str(d, &off)
	if !ev_ok {
		return false
	}
	fmt.println("  event:", ev)
	if off >= len(d) {
		return false
	}
	kind := d[off]
	off += 1
	if kind == 0x08 {
		if off + 4 > len(d) {
			return false
		}
		off += 4
	} else if kind != 0x03 {
		fmt.println("  script: expected object or ecma-array")
		return false
	}
	// iterate key-value pairs until end marker
	for !amf_at_end(d, off) && off < len(d) {
		key, key_ok := amf_read_str(d, &off)
		if !key_ok {
			break
		}
		if off >= len(d) {
			break
		}
		vtype := d[off]
		switch vtype {
		case 0x00:
			// num
			off += 1
			n, ok := amf_read_num(d, &off)
			if !ok {
				return false
			}
			fmt.printf("  %s = %v\n", key, n)
		case 0x01:
			// bool
			off += 1
			if off >= len(d) {
				return false
			}
			fmt.printf("  %s = %v\n", key, d[off] != 0)
			off += 1
		case 0x02:
			// str
			off += 1
			s, ok := amf_read_str(d, &off)
			if !ok {
				return false
			}
			fmt.printf("  %s = %q\n", key, s)
		case 0x05:
			// null
			off += 1
			fmt.printf("  %s = null\n", key)
		case:
			if !amf_skip_val(d, &off) {
				return false
			}
		}
	}
	if off + 3 <= len(d) {
		off += 3 // consume end marker
	}
	return true
}


print_flv_summary :: proc(flv: Flv) {
	n_audio, n_video, n_script, n_other := 0, 0, 0, 0
	for t in flv.tags {
		switch t.header.tag_type {
		case TAG_AUDIO:
			n_audio += 1
		case TAG_VIDEO:
			n_video += 1
		case TAG_SCRIPT:
			n_script += 1
		case:
			n_other += 1
		}
	}

	fmt.println("")
	fmt.println("FLV stata")
	fmt.println("           ")
	fmt.println("signature:  ", flv.header.signature)
	fmt.println("version:    ", flv.header.version)
	fmt.println("has audio:  ", flv.header.has_audio)
	fmt.println("has video:  ", flv.header.has_video)
	fmt.println("data offset:", flv.header.data_offset)
	fmt.println("prev tag 0: ", flv.prev_tag_size_0)
	fmt.println("tags:       ", len(flv.tags))
	fmt.printf("  audio=%d video=%d script=%d other=%d\n", n_audio, n_video, n_script, n_other)

	lim := len(flv.tags)
	if lim > 20 {
		lim = 20
	}

	fmt.println("")
	fmt.println("First tags:")
	fmt.println("             ")

	// track nal_len_size from the last AVC config we saw
	nls: u8 = 4

	for i := 0; i < lim; i += 1 {
		t := flv.tags[i]
		fmt.printf(
			"#%d off=%d ts=%d %s size=%d\n",
			i,
			t.offset,
			t.header.timestamp,
			tag_name(t.header.tag_type),
			t.header.data_size,
		)

		switch t.header.tag_type {
		case TAG_VIDEO:
			vp, vok := parse_video_payload(t.payload)
			if !vok {
				continue
			}
			fmt.printf(
				"  frame=%s codec=%s avc=%s ctime=%d\n",
				frame_name(vp.frame_type),
				codec_name(vp.codec_id),
				avc_type_name(vp.avc_packet_type),
				vp.composition_time,
			)
			if vp.codec_id == CODEC_AVC && vp.avc_packet_type == AVC_SEQ_HDR {
				cfg, cfg_ok := parse_avc_config(vp.data)
				if cfg_ok {
					print_avc_config(cfg)
					nls = cfg.nal_len_size
					free_avc_config(&cfg)
				}
			} else if vp.codec_id == CODEC_AVC && vp.avc_packet_type == AVC_NALU {
				nalus, nok := parse_avc_nalus(vp.data, nls)
				if nok {
					max := len(nalus)
					if max > 4 {
						max = 4
					}
					fmt.printf("  nalus=%d first:", len(nalus))
					for j := 0; j < max; j += 1 {
						fmt.printf(" %s(%d)", nalu_name(nalus[j].nal_type), nalus[j].size)
					}
					fmt.println()
					delete(nalus)
				}
			}

		case TAG_AUDIO:
			ap, aok := parse_audio_payload(t.payload)
			if !aok {
				continue
			}
			if ap.sound_format == SND_AAC {
				fmt.printf(
					"  fmt=%s aac=%s\n",
					snd_fmt_name(ap.sound_format),
					aac_type_name(ap.aac_packet_type),
				)
				if ap.aac_packet_type == AAC_SEQ_HDR {
					ac, acok := parse_aac_config(ap.data)
					if acok {
						fmt.printf(
							"  aac: obj_type=%d rate=%s channels=%d\n",
							ac.audio_object_type,
							sample_rate_name(ac.sample_rate_index),
							ac.channel_config,
						)
					}
				}
			} else {
				fmt.printf(
					"  fmt=%s rate_idx=%d size=%d stereo=%d\n",
					snd_fmt_name(ap.sound_format),
					ap.sound_rate,
					ap.sound_size,
					ap.sound_type,
				)
			}

		case TAG_SCRIPT:
			parse_script_metadata(t.payload)
		}
	}
}

// frees all
free_flv :: proc(flv: ^Flv) {
	delete(flv.tags)
	delete(flv.data)
}


main :: proc() {
	// video only
	f1, ok1 := ffmpeg_gen_flv()
	if !ok1 {
		fmt.println("error: cant create h264.flv")
		os.exit(-1)
	}
	flv1, p1ok := parse_flv(f1)
	if !p1ok {
		fmt.println("error: cant parse h264.flv")
		os.exit(-1)
	}
	defer free_flv(&flv1)
	print_flv_summary(flv1)

	fmt.println("")
	fmt.println("")

	// video + audio
	f2, ok2 := ffmpeg_gen_flv_av()
	if !ok2 {
		fmt.println("error: cant create av.flv")
		os.exit(-1)
	}
	flv2, p2ok := parse_flv(f2)
	if !p2ok {
		fmt.println("error: cant parse av.flv")
		os.exit(-1)
	}
	defer free_flv(&flv2)
	print_flv_summary(flv2)
}
