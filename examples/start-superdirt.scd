// Run using start-audio.ps1, which supplies sclang's language port.
// Windows reserves 57061-57160 on the development machine.
// Keep both the language listener and the audio server outside that range.
(
s = Server(\musicLab, NetAddr("127.0.0.1", 57210));
Server.default = s;
s.options.numInputBusChannels = 0;
s.options.numOutputBusChannels = 2;
s.options.numBuffers = 8192;
s.options.memSize = 262144;
s.options.maxNodes = 32768;
s.latency = 0.3;
s.waitForBoot {
    // Native UGens only: no SC3 plugins are needed for these pitched notes.
    SynthDef(\musicLabTone, { |out=0, freq=440, sustain=0.2, pan=0, gain=1|
        var envelope = EnvGen.kr(Env.perc(0.01, (sustain - 0.01).max(0.02)), doneAction: 2);
        Out.ar(out, Pan2.ar(SinOsc.ar(freq) * envelope * gain * 0.18, pan));
    }).add;
    s.sync;
    ~dirt = SuperDirt(2, s);
    ~dirt.loadSoundFiles;
    s.sync;
    // Allow the separate WSL machine to send OSC messages.
    ~dirt.start(57200, 0 ! 12, NetAddr("0.0.0.0"));
    SuperDirt.default = ~dirt;
    "MUSIC LAB READY: SuperDirt UDP 57200; audio server UDP 57210".postln;
    // Short, silent startup verification; disabled for normal use.
    if("MUSIC_LAB_SMOKE_TEST".getenv == "1") {
        SystemClock.sched(10, { s.quit; 0.exit; nil });
    };
};
)
