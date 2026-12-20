FROM node:26.15.1-trixie-slim@sha256:4c639e467eb49f2898bf18c790355d70dbc50d4b179af2370e202e30e57d96bf AS base
ARG DEBIAN_FRONTEND=noninteractive

WORKDIR /usr/src/app

ENV LD_LIBRARY_PATH=/usr/local/lib \
  LD_RUN_PATH=/usr/local/lib

COPY configure-apt.sh ./

RUN mkdir -p /usr/share/postgresql-common/pgdg

ADD --chmod=644 https://www.postgresql.org/media/keys/ACCC4CF8.asc /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc

# Install ca-certificates first, then setup PostgreSQL repository
RUN ./configure-apt.sh && \
  apt-get update && \
  apt-get install --no-install-recommends -yqq ca-certificates && \
  . /etc/os-release && \
  echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt ${VERSION_CODENAME}-pgdg main" > /etc/apt/sources.list.d/pgdg.list && \
  apt-get update && \
  apt-get install --no-install-recommends -yqq \
  git \
  autoconf \
  automake \
  libtool \
  libltdl-dev \
  build-essential \
  cmake \
  jq \
  libbrotli-dev \
  # libde265 v1.0.16 includes a fix for HDR images
  libde265-dev/testing \
  libexif-dev \
  libexpat1-dev \
  libglib2.0-dev \
  libgsf-1-dev \
  libmimalloc3 \
  # libjpeg62-turbo-dev is just for building libvips; the final image uses jpegli (/usr/local/lib/libjpeg.so.62)
  libjpeg62-turbo-dev \
  liblcms2-dev \
  libopenjp2-7-dev \
  librsvg2-dev \
  libspng-dev \
  libtiff-dev \
  meson \
  ninja-build \
  pkg-config \
  wget \
  unzip \
  zlib1g \
  postgresql-client-14 \
  postgresql-client-15 \
  postgresql-client-16 \
  postgresql-client-17 \
  postgresql-client-18 \
  postgresql-client-19 \
  pigz \
  tini \
  make \
  ocl-icd-libopencl1 \
  libopenmpt0 \
  libbluray2 \
  libvpx9 \
  libzvbi0 \
  libmp3lame0 \
  libopus0 \
  libtheora0 \
  libvorbis0a \
  libvorbisenc2 \
  libx264-164 \
  libdav1d-dev \
  libhwy-dev \
  libwebp-dev \
  libio-compress-brotli-perl \
  libaom-dev && \
  rm -rf /var/lib/apt/lists

FROM base AS geodata

ADD https://download.geonames.org/export/dump/cities500.zip /build/geodata/cities500.zip
ADD --chmod=444 https://download.geonames.org/export/dump/admin1CodesASCII.txt /build/geodata/admin1CodesASCII.txt
ADD --chmod=444 https://download.geonames.org/export/dump/admin2Codes.txt /build/geodata/admin2Codes.txt
ADD --chmod=444 https://download.geonames.org/export/dump/countryInfo.txt /build/geodata/countryInfo.txt
ADD --chmod=444 https://raw.githubusercontent.com/nvkelso/natural-earth-vector/v5.1.2/geojson/ne_10m_admin_0_countries.geojson /build/geodata/ne_10m_admin_0_countries.geojson

RUN umask 0333 && unzip /build/geodata/cities500.zip -d /build/geodata/ && \
  rm /build/geodata/cities500.zip && date --iso-8601=seconds | tr -d "\n" > /build/geodata/geodata-date.txt

FROM base AS jpegli

COPY sources/jpegli.json sources/jpegli.sh ./
COPY sources/jpegli-patches/ ./jpegli-patches/
RUN ./jpegli.sh

FROM base AS libheif

COPY sources/libheif.json sources/libheif.sh ./
RUN ./libheif.sh

FROM base AS libjxl

COPY sources/libjxl.json sources/libjxl.sh ./
RUN ./libjxl.sh

FROM base AS libultrahdr

COPY sources/libultrahdr.json sources/libultrahdr.sh ./
RUN ./libultrahdr.sh

FROM base AS libraw

COPY sources/libraw.json sources/libraw.sh ./
RUN ./libraw.sh

FROM libraw AS imagemagick

COPY --from=libheif /usr/local/lib/ /usr/local/lib/libheif/
COPY --from=libheif /usr/local/include/libheif/ /usr/local/include/libheif/

COPY --from=libjxl /usr/local/lib/ /usr/local/lib/libjxl/
COPY --from=libjxl /usr/local/include/jxl/ /usr/local/include/jxl/

COPY --from=libultrahdr /usr/local/lib/ /usr/local/lib/libultrahdr/
COPY --from=libultrahdr /usr/local/include/ultrahdr_api.h /usr/local/include/

COPY --from=jpegli /usr/local/lib/ /usr/local/lib/jpegli/
COPY --from=jpegli /usr/local/include/jconfig.h /usr/local/include/jmorecfg.h /usr/local/include/jpeglib.h /usr/local/include/

# COPY resolves symlinks unless copying the enclosing folder, so this is a workaround to get the correct result.
RUN cp -r /usr/local/lib/libheif/libheif* /usr/local/lib/libjxl/libjxl* /usr/local/lib/libultrahdr/libuhdr* /usr/local/lib/jpegli/libjpeg.so* /usr/local/lib && \
  mv /usr/local/lib/libheif/pkgconfig/* /usr/local/lib/libjxl/pkgconfig/* /usr/local/lib/libultrahdr/pkgconfig/* /usr/local/lib/pkgconfig && \
  rm -r /usr/local/lib/libheif /usr/local/lib/libjxl /usr/local/lib/libultrahdr /usr/local/lib/jpegli

COPY sources/imagemagick.json sources/imagemagick.sh ./
RUN ./imagemagick.sh

FROM imagemagick AS libvips

COPY sources/libvips.json sources/libvips.sh ./
RUN ./libvips.sh

FROM base AS dev

COPY packages/ffmpeg.json packages/ffmpeg.sh ./
RUN apt-get update && \
  ./ffmpeg.sh && \
  rm -rf /var/lib/apt/lists

COPY --from=base /usr/bin/tini /usr/bin/tini
COPY --from=base /usr/bin/make /usr/bin/make
COPY --from=libvips /usr/local/lib/ /usr/local/lib/
COPY --from=libvips /usr/local/bin/vips* /usr/local/bin/
COPY --from=libvips /usr/local/include/vips/ /usr/local/include/vips/
COPY --from=geodata /build/geodata /build/geodata

ENV LD_LIBRARY_PATH=/usr/lib/wsl/lib

RUN ldconfig /usr/local/lib

COPY packages/ ./packages/
RUN jq -s '.' packages/*.json > /tmp/packages.json
COPY sources/ ./sources/
RUN jq -s '.' sources/*.json > /tmp/sources.json
RUN jq -n \
  --slurpfile sources /tmp/sources.json \
  --slurpfile packages /tmp/packages.json \
  '{sources: $sources[0], packages: $packages[0]}' \
  > /build/build-lock.json

FROM node:26.15.1-trixie-slim@sha256:4c639e467eb49f2898bf18c790355d70dbc50d4b179af2370e202e30e57d96bf AS prod
ARG DEBIAN_FRONTEND=noninteractive

# renovate: datasource=custom.intel-igc depName=intel/intel-graphics-compiler
ARG IGC_VERSION=2.43.9+23453
# renovate: datasource=custom.intel-opencl-icd depName=intel/compute-runtime
ARG COMPUTE_RUNTIME_VERSION=26.44.40734.8-0
# renovate: datasource=custom.intel-gmmlib depName=intel/compute-runtime
ARG GMMLIB_VERSION=22.10.2

WORKDIR /build

COPY configure-apt.sh packages/ffmpeg.json packages/ffmpeg.sh ./

RUN mkdir -p /usr/share/postgresql-common/pgdg

ADD --chmod=644 https://www.postgresql.org/media/keys/ACCC4CF8.asc /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc

RUN ./configure-apt.sh && \
  apt-get update && \
  apt-get install curl ca-certificates --no-install-recommends -yqq && \
  . /etc/os-release && \
  echo "deb [signed-by=/usr/share/postgresql-common/pgdg/apt.postgresql.org.asc] https://apt.postgresql.org/pub/repos/apt ${VERSION_CODENAME}-pgdg main" > /etc/apt/sources.list.d/pgdg.list && \
  apt-get update && \
  apt-get install --no-install-recommends -yqq \
  jq \
  libde265-0/testing \
  libexif12 \
  libexpat1 \
  libgcc-s1 \
  libglib2.0-0 \
  libgomp1 \
  libgsf-1-114 \
  liblcms2-2 \
  liblqr-1-0 \
  libltdl7 \
  libopenexr-3-1-30 \
  libopenjp2-7 \
  librsvg2-2 \
  libspng0 \
  libtiff6 \
  tini \
  wget \
  zlib1g \
  ocl-icd-libopencl1 \
  postgresql-client-14 \
  postgresql-client-15 \
  postgresql-client-16 \
  postgresql-client-17 \
  postgresql-client-18 \
  postgresql-client-19 \
  pigz \
  libio-compress-brotli-perl \
  libwebp7 \
  libwebpdemux2 \
  libwebpmux3 \
  libhwy1t64 \
  libaom3 && \
  ./ffmpeg.sh && \
  if [ $(arch) = "x86_64" ]; then \
  # Old driver
  wget https://github.com/intel/intel-graphics-compiler/releases/download/igc-1.0.17537.24/intel-igc-core_1.0.17537.24_amd64.deb && \
  wget https://github.com/intel/intel-graphics-compiler/releases/download/igc-1.0.17537.24/intel-igc-opencl_1.0.17537.24_amd64.deb && \
  wget https://github.com/intel/compute-runtime/releases/download/24.35.30872.36/intel-opencl-icd-legacy1_24.35.30872.36_amd64.deb && \
  # New driver
  IGC_TAG="${IGC_VERSION%%+*}" && \
  CR_TAG="${COMPUTE_RUNTIME_VERSION%-*}" && \
  wget "https://github.com/intel/intel-graphics-compiler/releases/download/v${IGC_TAG}/intel-igc-core-2_${IGC_VERSION}_amd64.deb" && \
  wget "https://github.com/intel/intel-graphics-compiler/releases/download/v${IGC_TAG}/intel-igc-opencl-2_${IGC_VERSION}_amd64.deb" && \
  wget "https://github.com/intel/compute-runtime/releases/download/${CR_TAG}/intel-opencl-icd_${COMPUTE_RUNTIME_VERSION}_amd64.deb" && \
  # OpenCL on Nova Lake requires the Intel Level Zero driver.
  wget "https://github.com/intel/compute-runtime/releases/download/${CR_TAG}/libze-intel-gpu1_${COMPUTE_RUNTIME_VERSION}_amd64.deb" && \
  # Shared libigdgmm1
  wget -nv "https://github.com/intel/compute-runtime/releases/download/${CR_TAG}/libigdgmm12_${GMMLIB_VERSION}_amd64.deb" && \
  dpkg -i *.deb && \
  # intel-igc-opencl ships libopencl-clang.so and .so.14 as two identical files
  ln -sf libopencl-clang.so.14 /usr/local/lib/libopencl-clang.so; \
  fi && \
  # use shared libraries
  (cd /usr/lib/jellyfin-ffmpeg/lib && \
  rm -f libdav1d.so* libfontconfig.so* libfreetype.so* libfribidi.so* libharfbuzz.so* libigdgmm.so* libz.so*) && \
  apt-get install -t testing --no-install-recommends -yqq libmimalloc3 && \
  apt-get remove -yqq jq wget ca-certificates && \
  apt-get autoremove -yqq && \
  apt-get clean && \
  rm -rf \
  configure-apt.sh \
  ffmpeg* \
  *.deb \
  /var/lib/apt/lists \
  /usr/lib/$(arch)-linux-gnu/libjpeg.so* \
  /usr/share/doc/libjpeg62-turbo \
  /usr/share/lintian/overrides/libjpeg62-turbo

COPY --from=dev /usr/local/lib/ /usr/local/lib/
COPY --from=dev /build/ /build/

COPY policy.xml /etc/ImageMagick/policy.xml

WORKDIR /usr/src/app

ENV LD_LIBRARY_PATH=/usr/lib/wsl/lib \
  # jellyfin-ffmpeg keeps its Vulkan ICD manifests outside the loader's default search path
  XDG_DATA_DIRS=/usr/lib/jellyfin-ffmpeg/share:/usr/local/share:/usr/share \
  MAGICK_CONFIGURE_PATH=/etc/ImageMagick

RUN ldconfig /usr/local/lib
