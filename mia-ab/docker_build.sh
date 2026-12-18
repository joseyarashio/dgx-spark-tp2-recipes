#!/bin/bash
# B1: Mia v1.4.5 image build exactly as prepare.sh step 2, BASE_IMAGE=tensorfold-glm53:v0.6.0 (local; no pull)
cd /home/joseyarashio/mia-ab/build/ctx
docker build -t tensorfold-dsv41:dsv41-mul1-tp2-d65763efadaf -f Dockerfile \
  --build-arg BASE_IMAGE=tensorfold-glm53:v0.6.0 \
  --build-arg TF_REPO=https://github.com/ashhart/TensorFold.git \
  --build-arg TF_REF=83b5b7f186570f74066f31454b43f499d54a8628 \
  --build-arg ZIG_VERSION=0.17.0 \
  --build-arg ZIG_SHA256=9e8d11661d4ae3bd57702a3832781e23ad151dde5798e16a5ccd503f65234ff8 \
  --build-arg ZIG_MIRRORS=https://zig.linus.dev/zig \
  --build-arg IMAGE_HASH=d65763efadaf --progress=plain . 
echo "BUILD rc=$?"
