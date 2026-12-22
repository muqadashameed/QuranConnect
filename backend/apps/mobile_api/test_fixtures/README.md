# Synthetic speech test fixture

`synthetic_speech.wav` is computer-generated English speech from FFmpeg's
Flite filter. It contains no learner audio and no Quran quotation.

Generation command:

    ffmpeg -f lavfi -i "flite=text='Please listen to my voice. This is a test.':voice=slt" -ac 1 -ar 16000 -t 2 -map_metadata -1 synthetic_speech.wav

The fixture is checked in so developers can run speech detection tests
without a Flite-enabled version of FFmpeg. Tests vary its gain and sample rate.
