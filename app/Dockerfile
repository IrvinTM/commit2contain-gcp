# checkov:skip=CKV_DOCKER_2: Cloud Run ignores HEALTHCHECK and runs its own startup probe
# Distroless: Node.js only, no shell, npm or package manager.
FROM gcr.io/distroless/nodejs26-debian13:nonroot@sha256:1999add58ac3e8267655ac284abb7a518edd4bc39c2d41fa77beb50844421661
WORKDIR /app
COPY package.json server.js ./
# Numeric ID of the distroless "nonroot" user.
USER 65532:65532
EXPOSE 8080
# Start the app 
CMD ["server.js"]
