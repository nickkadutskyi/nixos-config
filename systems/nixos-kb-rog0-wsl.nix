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
      # has the same number. The context takes graphics memory from the model,
      # so a larger one makes every answer slower. Storing it in 8 bits and
      # leaving only 400 MiB of graphics memory free wins some of that back.
      ctx-size = 256000;
      cache-type-k = "q8_0";
      cache-type-v = "q8_0";
      fit-target = 400;
      # The model leaves memory after an hour without requests, and the next
      # request loads it again.
      sleep-idle-seconds = 3600;
      # The fastest of what was measured on this laptop. llama.cpp itself fits
      # as much as it can on the 8 GB graphics card, and the model's lookup
      # table stays on the SSD.
      threads = 10;
      lazy-mode = "on";
      spec-type = "draft-mtp";
      spec-draft-n-max = 2;
    };
  };
}
