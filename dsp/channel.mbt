///|
pub trait ChannelSpec {
  fn channel_count(Self) -> Int32
}

///|
pub struct Mono {}

///|
pub fn Mono::Mono() -> Mono {
  Mono::{ }
}

///|
pub impl ChannelSpec for Mono with fn channel_count(_self) {
  1
}

///|
pub extend Mono with ChannelSpec::{channel_count}

///|
pub struct Stereo {}

///|
pub fn Stereo::Stereo() -> Stereo {
  Stereo::{ }
}

///|
pub impl ChannelSpec for Stereo with fn channel_count(_self) {
  2
}

///|
pub extend Stereo with ChannelSpec::{channel_count}
