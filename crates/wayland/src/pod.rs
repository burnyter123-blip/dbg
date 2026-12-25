use crate::pipewire::{DATA_MEMORY_FILE, DATA_MEMORY_POINTER};

const TYPE_ID: u32 = 3;
const TYPE_INT: u32 = 4;
const TYPE_RECTANGLE: u32 = 10;
const TYPE_FRACTION: u32 = 11;
const TYPE_OBJECT: u32 = 15;
const TYPE_CHOICE: u32 = 19;

const TYPE_OBJECT_FORMAT: u32 = 0x40003;
const TYPE_OBJECT_PARAM_BUFFERS: u32 = 0x40004;

pub const PARAM_ENUM_FORMAT: u32 = 3;
pub const PARAM_FORMAT: u32 = 4;
const PARAM_BUFFERS: u32 = 5;

const CHOICE_RANGE: u32 = 1;
const CHOICE_ENUM: u32 = 3;
const CHOICE_FLAGS: u32 = 4;

const FORMAT_MEDIA_TYPE: u32 = 1;
const FORMAT_MEDIA_SUBTYPE: u32 = 2;
const FORMAT_VIDEO_FORMAT: u32 = 0x20001;
const FORMAT_VIDEO_SIZE: u32 = 0x20003;
const FORMAT_VIDEO_FRAMERATE: u32 = 0x20004;
const FORMAT_VIDEO_MAX_FRAMERATE: u32 = 0x20005;

const MEDIA_TYPE_VIDEO: u32 = 2;
const MEDIA_SUBTYPE_RAW: u32 = 1;

const BUFFERS_COUNT: u32 = 1;
const BUFFERS_DATA_TYPE: u32 = 6;

const VIDEO_RGBX: u32 = 7;
const VIDEO_BGRX: u32 = 8;
const VIDEO_RGBA: u32 = 11;
const VIDEO_BGRA: u32 = 12;

const MAXIMUM_FRAMES_PER_SECOND: u32 = 30;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct VideoFormat {
    pub width: u32,
    pub height: u32,
    pub red_first: bool,
}

pub type Pod = Vec<u64>;

fn value(kind: u32, body: &[u32]) -> Vec<u32> {
    let mut words = vec![size_of_val(body) as u32, kind];
    words.extend(body);
    if !words.len().is_multiple_of(2) {
        words.push(0);
    }
    words
}

fn choice(choice: u32, kind: u32, words_per_value: u32, values: &[u32]) -> Vec<u32> {
    let mut body = vec![choice, 0, words_per_value * 4, kind];
    body.extend(values);
    value(TYPE_CHOICE, &body)
}

fn object(kind: u32, parameter: u32, properties: &[(u32, Vec<u32>)]) -> Pod {
    let mut body = vec![kind, parameter];
    for (key, value) in properties {
        body.extend([*key, 0]);
        body.extend(value);
    }
    value(TYPE_OBJECT, &body)
        .as_chunks::<2>()
        .0
        .iter()
        .map(|words| {
            let bytes = words.map(u32::to_ne_bytes);
            u64::from_ne_bytes(*bytes.as_flattened().first_chunk().expect("two words"))
        })
        .collect()
}

pub fn offered_formats() -> [Pod; 2] {
    let maximum_framerates = [MAXIMUM_FRAMES_PER_SECOND, 1, 1, 1, MAXIMUM_FRAMES_PER_SECOND, 1];
    let limit = (
        FORMAT_VIDEO_MAX_FRAMERATE,
        choice(CHOICE_RANGE, TYPE_FRACTION, 2, &maximum_framerates),
    );
    [offered_format(Some(limit)), offered_format(None)]
}

fn offered_format(limit: Option<(u32, Vec<u32>)>) -> Pod {
    let formats = [VIDEO_BGRX, VIDEO_BGRX, VIDEO_BGRA, VIDEO_RGBX, VIDEO_RGBA];
    let sizes = [1920, 1080, 1, 1, 16384, 16384];
    let framerates = [0, 1, 0, 1, 1000, 1];
    let mut properties = vec![
        (FORMAT_MEDIA_TYPE, value(TYPE_ID, &[MEDIA_TYPE_VIDEO])),
        (FORMAT_MEDIA_SUBTYPE, value(TYPE_ID, &[MEDIA_SUBTYPE_RAW])),
        (FORMAT_VIDEO_FORMAT, choice(CHOICE_ENUM, TYPE_ID, 1, &formats)),
        (FORMAT_VIDEO_SIZE, choice(CHOICE_RANGE, TYPE_RECTANGLE, 2, &sizes)),
        (
            FORMAT_VIDEO_FRAMERATE,
            choice(CHOICE_RANGE, TYPE_FRACTION, 2, &framerates),
        ),
    ];
    properties.extend(limit);
    object(TYPE_OBJECT_FORMAT, PARAM_ENUM_FORMAT, &properties)
}

pub fn wanted_buffers() -> Pod {
    let data_types = (1 << DATA_MEMORY_FILE) | (1 << DATA_MEMORY_POINTER);
    object(
        TYPE_OBJECT_PARAM_BUFFERS,
        PARAM_BUFFERS,
        &[
            (BUFFERS_COUNT, choice(CHOICE_RANGE, TYPE_INT, 1, &[4, 3, 8])),
            (
                BUFFERS_DATA_TYPE,
                choice(CHOICE_FLAGS, TYPE_INT, 1, &[data_types]),
            ),
        ],
    )
}

pub fn parse_format(body: &[u32]) -> Option<VideoFormat> {
    let mut format = None;
    let mut size = None;
    let mut properties = body.get(2..)?;
    while let [key, _flags, byte_length, kind, rest @ ..] = properties {
        let length = (*byte_length as usize).div_ceil(4);
        let mut content = rest.get(..length)?;
        if *kind == TYPE_CHOICE {
            content = content.get(4..)?;
        }
        match *key {
            FORMAT_VIDEO_FORMAT => format = content.first().copied(),
            FORMAT_VIDEO_SIZE => size = Some((*content.first()?, *content.get(1)?)),
            _ => {}
        }
        properties = rest.get(length.next_multiple_of(2)..)?;
    }
    let (width, height) = size?;
    let red_first = match format? {
        VIDEO_BGRX | VIDEO_BGRA => false,
        VIDEO_RGBX | VIDEO_RGBA => true,
        _ => return None,
    };
    Some(VideoFormat {
        width,
        height,
        red_first,
    })
}
