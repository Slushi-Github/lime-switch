// lime-switch: NXVideoBackend.cpp
//
// Video backend for Nintendo Switch, implemented with FFmpeg (libavformat,
// libavcodec, libswscale and libswresample). Lime's VideoDecoder already owns
// the playback clock, the frame/audio queues, the YUV to RGBA conversion and
// the OpenAL output, so a backend only has to demux and decode.
//
// FFmpeg is the same engine libmpv uses internally, but unlike libmpv it hands
// out YUV planes and PCM on demand, which is exactly what VideoBackend asks
// for. There is no hardware decoding (NVDEC is not available to homebrew), so
// 720p H.264 decodes in software comfortably and 1080p is tighter.
//
// The audio and video threads of VideoDecoder decode at the same time and must
// not share decoder state, so this backend opens the file twice: one
// AVFormatContext for each stream.

#include "media/VideoDecoder.h"

#include <atomic>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

extern "C" {

#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>
#include <libavutil/display.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>
#include <libswresample/swresample.h>
#include <libswscale/swscale.h>

}

namespace lime {


	namespace {


		// Enabled with -DLIME_SWITCH_VIDEO_LOG in native/switch-files.xml, as it
		// is only useful while diagnosing a file that will not open
		#ifdef LIME_SWITCH_VIDEO_LOG
		#define VIDEO_LOG(...) do { printf (__VA_ARGS__); fflush (stdout); } while (0)
		#else
		#define VIDEO_LOG(...)
		#endif


		void LogError (const char* what, int error) {

			#ifdef LIME_SWITCH_VIDEO_LOG

			char buffer[AV_ERROR_MAX_STRING_SIZE] = { 0 };
			av_strerror (error, buffer, sizeof (buffer));
			VIDEO_LOG ("[lime-switch] video: %s failed: %s\n", what, buffer);

			#endif

		}


		// FFmpeg reads anything before the first ':' as a protocol name, so a
		// devoptab path such as "romfs:/assets/lime.mp4" or "sdmc:/video.mp4"
		// fails with "Protocol not found". Prefixing it with "file:" keeps the
		// path intact for the file protocol, which libnx resolves normally.
		const char* LocalPath (const char* path, char* buffer, size_t size) {

			if (!path) return path;

			const char* colon = strchr (path, ':');

			if (!colon || strncmp (path, "file:", 5) == 0) return path;

			// Keep real protocols ("http://", "tcp://", ...) untouched
			if (colon[1] == '/' && colon[2] == '/') return path;

			snprintf (buffer, size, "file:%s", path);
			return buffer;

		}


		// Mirrors AVFrame colorspace and color_range onto what Lime expects
		void SetColorInfo (VideoPlanes* planes, const AVFrame* frame, int width, int height) {

			switch (frame->colorspace) {

				case AVCOL_SPC_BT709:
					planes->colorMatrix = VIDEO_COLOR_MATRIX_BT709;
					break;

				case AVCOL_SPC_BT470BG:
				case AVCOL_SPC_SMPTE170M:
				case AVCOL_SPC_SMPTE240M:
					planes->colorMatrix = VIDEO_COLOR_MATRIX_BT601;
					break;

				case AVCOL_SPC_BT2020_NCL:
				case AVCOL_SPC_BT2020_CL:
					planes->colorMatrix = VIDEO_COLOR_MATRIX_BT2020;
					break;

				default:
					planes->colorMatrix = VideoBackend::GetDefaultColorMatrix (width, height);
					break;

			}

			planes->fullRange = frame->color_range == AVCOL_RANGE_JPEG;

			switch (frame->color_trc) {

				case AVCOL_TRC_SMPTE2084:
					planes->transfer = VIDEO_COLOR_TRANSFER_PQ;
					break;

				case AVCOL_TRC_ARIB_STD_B67:
					planes->transfer = VIDEO_COLOR_TRANSFER_HLG;
					break;

				default:
					planes->transfer = VIDEO_COLOR_TRANSFER_SDR;
					break;

			}

		}


		// A stream and everything needed to decode it on its own
		struct Stream {

			AVFormatContext* format = nullptr;
			AVCodecContext* codec = nullptr;
			AVFrame* frame = nullptr;
			AVPacket* packet = nullptr;
			AVStream* stream = nullptr;
			int index = -1;
			bool ended = false;
			bool flushing = false;
			bool failed = false;

		};


		bool OpenStream (Stream* out, const char* path, AVMediaType type, AVIOInterruptCB* interrupt, int* error) {

			const char* name = type == AVMEDIA_TYPE_VIDEO ? "video" : "audio";

			out->format = avformat_alloc_context ();

			if (!out->format) {
				*error = AVERROR (ENOMEM);
				LogError (name, *error);
				return false;
			}

			if (interrupt) out->format->interrupt_callback = *interrupt;

			char localPath[1400];
			const char* input = LocalPath (path, localPath, sizeof (localPath));

			*error = avformat_open_input (&out->format, input, nullptr, nullptr);

			if (*error < 0) {
				out->format = nullptr;
				LogError (name, *error);
				return false;
			}

			*error = avformat_find_stream_info (out->format, nullptr);

			if (*error < 0) {
				LogError ("avformat_find_stream_info", *error);
				return false;
			}

			const AVCodec* decoder = nullptr;
			out->index = av_find_best_stream (out->format, type, -1, -1, &decoder, 0);

			if (out->index < 0 || !decoder) {
				*error = out->index < 0 ? out->index : AVERROR_DECODER_NOT_FOUND;
				return false;
			}

			out->stream = out->format->streams[out->index];
			out->codec = avcodec_alloc_context3 (decoder);

			if (!out->codec) {
				*error = AVERROR (ENOMEM);
				LogError (name, *error);
				return false;
			}

			*error = avcodec_parameters_to_context (out->codec, out->stream->codecpar);

			if (*error < 0) {
				LogError (name, *error);
				return false;
			}

			// More than one decoding thread helps a lot at 720p and above. Lime
			// decodes both streams at once, so keep the total modest.
			out->codec->thread_count = 2;
			out->codec->pkt_timebase = out->stream->time_base;

			*error = avcodec_open2 (out->codec, decoder, nullptr);

			if (*error < 0) {
				LogError (name, *error);
				return false;
			}

			out->frame = av_frame_alloc ();
			out->packet = av_packet_alloc ();

			if (!out->frame || !out->packet) {
				*error = AVERROR (ENOMEM);
				return false;
			}

			return true;

		}


		void CloseStream (Stream* stream) {

			if (stream->packet) av_packet_free (&stream->packet);
			if (stream->frame) av_frame_free (&stream->frame);
			if (stream->codec) avcodec_free_context (&stream->codec);
			if (stream->format) avformat_close_input (&stream->format);

			stream->stream = nullptr;
			stream->index = -1;

		}


		// Reads the next packet of this stream, skipping the others. Returns
		// AVERROR_EOF at the end, AVERROR_EXIT when interrupted.
		int ReadPacket (Stream* stream) {

			for (;;) {

				int result = av_read_frame (stream->format, stream->packet);

				if (result < 0) return result;
				if (stream->packet->stream_index == stream->index) return 0;

				av_packet_unref (stream->packet);

			}

		}


		// Decodes the next frame, feeding packets until one comes out.
		VideoDecodeResult DecodeNextFrame (Stream* stream) {

			for (;;) {

				int result = avcodec_receive_frame (stream->codec, stream->frame);

				if (result == 0) return VIDEO_DECODE_OK;
				if (result == AVERROR_EOF) return VIDEO_DECODE_END;

				if (result != AVERROR (EAGAIN)) return VIDEO_DECODE_ERROR;

				if (stream->flushing) {

					// Every packet was sent and the decoder has nothing left
					stream->flushing = false;
					return VIDEO_DECODE_END;

				}

				result = ReadPacket (stream);

				if (result == AVERROR_EOF) {

					// Drain what the decoder still holds
					avcodec_send_packet (stream->codec, nullptr);
					stream->flushing = true;
					continue;

				}

				if (result == AVERROR_EXIT) return VIDEO_DECODE_AGAIN;
				if (result < 0) return VIDEO_DECODE_ERROR;

				result = avcodec_send_packet (stream->codec, stream->packet);
				av_packet_unref (stream->packet);

				if (result == AVERROR (EAGAIN)) continue;
				if (result == AVERROR_EOF) {

					stream->flushing = true;
					continue;

				}

				if (result < 0) return VIDEO_DECODE_ERROR;

			}

		}


		double FrameTime (const Stream* stream, const AVFrame* frame, double fallback) {

			int64_t stamp = frame->best_effort_timestamp;

			if (stamp == AV_NOPTS_VALUE) stamp = frame->pts;
			if (stamp == AV_NOPTS_VALUE) return fallback;

			return stamp * av_q2d (stream->stream->time_base);

		}

	}


	class SwitchVideoBackend : public VideoBackend {


		public:

			SwitchVideoBackend () : interrupt (false) {}

			~SwitchVideoBackend () {

				Close ();

			}

			void Close () {

				if (sws) sws_freeContext (sws);

				if (swr) swr_free (&swr);

				CloseStream (&video);
				CloseStream (&audio);

				sws = nullptr;
				swr = nullptr;

				if (yuvData[0]) av_freep (&yuvData[0]);
				memset (yuvData, 0, sizeof (yuvData));
				memset (yuvLineSize, 0, sizeof (yuvLineSize));

				yuvWidth = 0;
				yuvHeight = 0;

				audioScratch.clear ();
				nextAudioTime = 0;
				interrupt = false;

			}

			VideoDecodeResult DecodeAudio (std::vector<unsigned char>* pcm, double* time) {

				if (!audio.codec) return VIDEO_DECODE_END;
				if (audio.failed) return VIDEO_DECODE_ERROR;

				for (;;) {

					VideoDecodeResult result = DecodeNextFrame (&audio);

					if (result == VIDEO_DECODE_AGAIN) return VIDEO_DECODE_AGAIN;
					if (result != VIDEO_DECODE_OK) return result;

					AVFrame* frame = audio.frame;

					if (!swr) {

						// The channel count and rate were fixed by Open, so the
						// converter only changes the sample format (and downmixes
						// when the file has more channels than Lime accepts)
						AVChannelLayout inLayout;
						AVChannelLayout outLayout;
						av_channel_layout_copy (&inLayout, &frame->ch_layout);
						av_channel_layout_default (&outLayout, audioChannels);

						int error = swr_alloc_set_opts2 (&swr, &outLayout, AV_SAMPLE_FMT_S16, audioRate,
							&inLayout, (AVSampleFormat)frame->format, frame->sample_rate, 0, nullptr);

						av_channel_layout_uninit (&inLayout);
						av_channel_layout_uninit (&outLayout);

						if (error < 0 || !swr || swr_init (swr) < 0) {
							audio.failed = true;
							return VIDEO_DECODE_ERROR;
						}

					}

					int outSamples = swr_get_out_samples (swr, frame->nb_samples);

					if (outSamples <= 0) continue;

					audioScratch.resize ((size_t)outSamples * audioChannels * 2);

					unsigned char* out = audioScratch.data ();
					int converted = swr_convert (swr, &out, outSamples, (const unsigned char**)frame->extended_data, frame->nb_samples);

					if (converted < 0) {
						audio.failed = true;
						return VIDEO_DECODE_ERROR;
					}

					if (converted == 0) continue;

					double stamp = FrameTime (&audio, frame, nextAudioTime);

					pcm->assign (audioScratch.begin (), audioScratch.begin () + (size_t)converted * audioChannels * 2);
					*time = stamp;

					nextAudioTime = stamp + (double)converted / (double)audioRate;
					return VIDEO_DECODE_OK;

				}

			}

			VideoDecodeResult DecodeVideo (VideoPlanes* planes, double* time, double* duration) {

				if (!video.codec) return VIDEO_DECODE_END;
				if (video.failed) return VIDEO_DECODE_ERROR;

				for (;;) {

					VideoDecodeResult result = DecodeNextFrame (&video);

					if (result != VIDEO_DECODE_OK) return result;

					AVFrame* frame = video.frame;
					int width = frame->width;
					int height = frame->height;

					if (width <= 0 || height <= 0) continue;

					if (!sws || width != yuvWidth || height != yuvHeight) {

						if (sws) sws_freeContext (sws);

						sws = sws_getContext (width, height, (AVPixelFormat)frame->format,
							width, height, AV_PIX_FMT_NV12, SWS_BILINEAR, nullptr, nullptr, nullptr);

						if (!sws) {
							video.failed = true;
							return VIDEO_DECODE_ERROR;
						}

						if (yuvData[0]) av_freep (&yuvData[0]);

						memset (yuvData, 0, sizeof (yuvData));
						memset (yuvLineSize, 0, sizeof (yuvLineSize));

						if (av_image_alloc (yuvData, yuvLineSize, width, height, AV_PIX_FMT_NV12, 32) < 0) {
							video.failed = true;
							return VIDEO_DECODE_ERROR;
						}

						yuvWidth = width;
						yuvHeight = height;

					}

					sws_scale (sws, frame->data, frame->linesize, 0, height, yuvData, yuvLineSize);

					planes->width = width;
					planes->height = height;

					planes->y = yuvData[0];
					planes->yStride = yuvLineSize[0];

					// NV12 keeps chroma interleaved as U, V pairs
					planes->u = yuvData[1];
					planes->v = yuvData[1] + 1;
					planes->uvStride = yuvLineSize[1];
					planes->uvPixelStride = 2;

					SetColorInfo (planes, frame, width, height);

					*time = FrameTime (&video, frame, 0);

					double frameDuration = frame->duration * av_q2d (video.stream->time_base);

					if (frameDuration <= 0 && video.stream->avg_frame_rate.num > 0) {
						frameDuration = av_q2d (av_inv_q (video.stream->avg_frame_rate));
					}

					*duration = frameDuration;

					return VIDEO_DECODE_OK;

				}

			}

			void Interrupt () {

				interrupt = true;

			}

			bool Open (const char* path, bool hardwareDecoding, VideoStreamInfo* info) {

				Close ();

				VIDEO_LOG ("[lime-switch] video: opening %s\n", path ? path : "(null)");

				interruptCallback.opaque = this;
				interruptCallback.callback = [] (void* opaque) -> int {
					return ((SwitchVideoBackend*)opaque)->interrupt ? 1 : 0;
				};

				int error = 0;

				// Video is optional: a file may be audio only, and the video
				// stream may use a codec this build of FFmpeg lacks
				if (OpenStream (&video, path, AVMEDIA_TYPE_VIDEO, &interruptCallback, &error)) {

					info->hasVideo = true;
					info->width = video.codec->width > 0 ? video.codec->width : video.stream->codecpar->width;
					info->height = video.codec->height > 0 ? video.codec->height : video.stream->codecpar->height;

					AVRational rate = av_guess_frame_rate (video.format, video.stream, nullptr);
					info->frameRate = rate.num > 0 && rate.den > 0 ? av_q2d (rate) : 0;

					AVRational aspect = video.stream->sample_aspect_ratio;

					if (!aspect.num || !aspect.den) {
						aspect = video.codec->sample_aspect_ratio;
					}

					info->pixelAspectRatio = aspect.num > 0 && aspect.den > 0 ? av_q2d (aspect) : 1.0;
					info->rotation = GetRotation (video.stream);

				} else {

					CloseStream (&video);
					info->videoUnsupported = error != AVERROR_STREAM_NOT_FOUND;

				}

				if (OpenStream (&audio, path, AVMEDIA_TYPE_AUDIO, &interruptCallback, &error)) {

					int channels = audio.stream->codecpar->ch_layout.nb_channels;

					if (channels < 1) channels = audio.codec->ch_layout.nb_channels;

					// VideoDecoder only takes mono or stereo, and OpenAL is
					// stereo here, so wider tracks are downmixed
					audioChannels = channels > 2 ? 2 : (channels > 0 ? channels : 2);
					audioRate = audio.stream->codecpar->sample_rate;

					if (audioRate <= 0) audioRate = audio.codec->sample_rate;
					if (audioRate <= 0) audioRate = 48000;

					info->hasAudio = true;
					info->audioChannels = audioChannels;
					info->audioSampleRate = audioRate;

				} else {

					CloseStream (&audio);
					info->audioUnsupported = error != AVERROR_STREAM_NOT_FOUND;

				}

				if (!info->hasVideo && !info->hasAudio) return false;

				AVFormatContext* container = video.format ? video.format : audio.format;
				info->duration = container->duration != AV_NOPTS_VALUE ? container->duration / (double)AV_TIME_BASE : 0;

				if (info->duration <= 0 && video.stream && video.stream->duration != AV_NOPTS_VALUE) {
					info->duration = video.stream->duration * av_q2d (video.stream->time_base);
				}

				nextAudioTime = 0;

				VIDEO_LOG ("[lime-switch] video: opened %s -> video=%d audio=%d %dx%d %.2fs, %d ch @ %d Hz\n",
					path ? path : "(null)", info->hasVideo ? 1 : 0, info->hasAudio ? 1 : 0,
					info->width, info->height, info->duration, info->audioChannels, info->audioSampleRate);

				return true;

			}

			void PrepareSeek () {

				Interrupt ();

			}

			bool Seek (double time) {

				bool seeked = false;

				if (video.format) seeked = SeekStream (&video, time) || seeked;
				if (audio.format) seeked = SeekStream (&audio, time) || seeked;

				// Seek ends both the interrupt and whatever a seek interrupted
				interrupt = false;

				if (audio.format) {

					nextAudioTime = time;

					if (swr) {
						// Drop the samples the converter still holds
						swr_convert (swr, nullptr, 0, nullptr, 0);
					}

				}

				return seeked;

			}

			bool SupportsTextures () { return false; }


		private:

			static int GetRotation (AVStream* stream) {

				const AVPacketSideData* side = nullptr;

				#if LIBAVFORMAT_VERSION_MAJOR >= 60
				side = av_packet_side_data_get (stream->codecpar->coded_side_data, stream->codecpar->nb_coded_side_data, AV_PKT_DATA_DISPLAYMATRIX);
				#else
				side = av_stream_get_side_data (stream, AV_PKT_DATA_DISPLAYMATRIX, nullptr);
				#endif

				if (side && side->size >= 9 * sizeof (int32_t)) {

					// Positive angles are counterclockwise, and Lime wants the
					// clockwise turn that shows the frames upright
					double degrees = -av_display_rotation_get ((const int32_t*)side->data);

					if (!std::isnan (degrees)) {
						degrees = fmod (fmod (degrees, 360.0) + 360.0, 360.0);
						return (int)lround (degrees);
					}

				}

				AVDictionaryEntry* rotate = av_dict_get (stream->metadata, "rotate", nullptr, 0);

				if (rotate) {
					double degrees = atof (rotate->value);
					degrees = fmod (fmod (degrees, 360.0) + 360.0, 360.0);
					return (int)lround (degrees);
				}

				return 0;

			}

			static bool SeekStream (Stream* stream, double time) {

				int64_t stamp = (int64_t)(time / av_q2d (stream->stream->time_base) + 0.5);

				if (av_seek_frame (stream->format, stream->index, stamp, AVSEEK_FLAG_BACKWARD) < 0) {
					return false;
				}

				avcodec_flush_buffers (stream->codec);

				stream->ended = false;
				stream->flushing = false;

				av_packet_unref (stream->packet);
				av_frame_unref (stream->frame);

				return true;

			}

			Stream video;
			Stream audio;

			SwrContext* swr = nullptr;
			SwsContext* sws = nullptr;

			std::atomic<bool> interrupt;
			AVIOInterruptCB interruptCallback;

			std::vector<unsigned char> audioScratch;
			double nextAudioTime = 0;
			int audioChannels = 2;
			int audioRate = 48000;

			unsigned char* yuvData[4] = {};
			int yuvLineSize[4] = {};
			int yuvWidth = 0;
			int yuvHeight = 0;

	};


	VideoBackend* VideoBackend::Create () {

		return new SwitchVideoBackend ();

	}


	bool VideoBackend::IsSupported () {

		return true;

	}

}
