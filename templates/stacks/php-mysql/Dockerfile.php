FROM php:8.3-fpm-alpine

# Install system dependencies
RUN apk add --no-cache \
    libpng-dev \
    libjpeg-turbo-dev \
    libwebp-dev \
    libzip-dev \
    zip \
    unzip \
    git

# Configure and install PHP extensions
RUN docker-php-ext-configure gd \
      --with-jpeg \
      --with-webp \
 && docker-php-ext-install \
      gd \
      pdo \
      pdo_mysql \
      mysqli \
      zip \
      opcache

# Install Composer
COPY --from=composer:latest /usr/bin/composer /usr/bin/composer

WORKDIR /var/www/html

# Copy source code and ensure proper permissions
COPY src/ .
RUN chown -R www-data:www-data /var/www/html
