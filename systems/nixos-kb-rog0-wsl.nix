{
  # Qwen4 for the tailnet, at http://kb-rog0:8080. It runs on Windows, where it
  # writes up to a third faster than in WSL.
  windows.llama-cpp = {
    enable = true;
    shareOnTailnet = true;
    build = "b13813";
    archives = {
      "llama-b13813-bin-win-cuda-13.5-x64.zip" = "a5f90c61bb1c3b758c822ac37c4d82284ca4aaf7c3a792dc6bbb4c7434a1bfc5";
      "cudart-llama-bin-win-cuda-13.5-x64.zip" = "c2bf4cc202bfbaaa7a0b75f5082457c3811326947bb216059b72839d844e9cba";
    };
    # This build with https://github.com/ggml-org/llama.cpp/pull/36188, for this
    # laptop's graphics card only. Without it, switching between long sessions,
    # as subagents do, can stop the server with "CUDA error: out of memory".
    #
    # Once a release has that fix, update `build` and `archives` to it, and
    # remove:
    # - this comment and `patchedFiles`
    # - on Windows, llama-cpp\patched and the unused folders in llama-cpp\bin
    # - if nothing else needs patching, the `patchedFiles` option and `bin` in
    #   modules/nixos/windows/llama-cpp.nix, and in llama-cpp-setup.ps1 the two
    #   loops over patchedFiles, with `$setup.bin` back to `$setup.build`
    patchedFiles."ggml-cuda.dll" = "7676ba85ad0263065df1cb78af459e06de44c6117ce9681dfe04ad702889f1f6";
    model = rec {
      repository = "unsloth/Qwen4-35B-A3B-GGUF";
      revision = "e1bd2361e113c6445bcacb4f1f9c8b99e46a2dda";
      main = "UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf";
      files = {
        ${main} = "a890a0e126b81d9718d67d35f848c6e92d63d25e34984d4d2d663cedb40fd9ce";
        "UD-Q4_K_XL/Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf" =
          "419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4";
      };
    };
    settings = {
      alias = "qwen4";
      # Answer only at this address and localhost, so other websites open in a
      # browser on the tailnet can't use it.
      cors-origins = "http://kb-rog0:8080";
      parallel = 1;
      # Seven in ten coding agent sessions stay below this size. opencode.json
      # has the same number. Stored in 8 bits, it takes less graphics memory.
      ctx-size = 256000;
      cache-type-k = "q8_0";
      cache-type-v = "q8_0";
      # Everything on the 8 GB graphics card except the experts, which are most
      # of the model. Without this, llama.cpp calculates a slower split, and
      # after sleeping it puts twice as much on the card as fits.
      fit = "off";
      n-gpu-layers = 99;
      n-cpu-moe = 41;
      # The model leaves memory after a day without requests, and the next
      # request loads it again. That also deletes what it has read, so a long
      # session then takes minutes to continue. A day keeps it until the next
      # one, and nobody else needs this laptop's memory.
      sleep-idle-seconds = 24 * 3600;
      # The fastest of what was measured on this laptop. The model's lookup
      # table stays on the SSD.
      threads = 10;
      lazy-mode = "on";
      spec-type = "draft-mtp";
      spec-draft-n-max = 2;
    };
  };
}
